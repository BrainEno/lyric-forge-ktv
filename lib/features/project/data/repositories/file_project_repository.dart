import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../../../core/diagnostics/app_logger.dart';
import '../../../../core/persistence/atomic_json_file.dart';
import '../../../../core/persistence/serial_write_queue.dart';
import '../../../player/domain/repositories/local_media_metadata_repository.dart';
import '../../../player/domain/services/audio_path_canonicalizer.dart';
import '../../../player/domain/services/playback_lyrics_project_linker.dart';
import '../../../player/domain/services/playback_session_service.dart';
import '../../domain/models/project_manifest.dart';
import '../../domain/repositories/project_repository.dart';

/// File-backed project repository used by the desktop app.
///
/// The repository lazily restores all manifests from a single JSON document and
/// rewrites it through a temporary file after every mutation. This keeps the
/// existing repository contract while making projects survive app restarts.
class FileProjectRepository
    implements ProjectRepository, ProjectRecordRestorer {
  static const int _schemaVersion = 1;

  static final AtomicJsonValidator _isValidStoreJson = AtomicJsonFile.versioned(
    currentVersion: _schemaVersion,
    validate: _isValidPayloadJson,
  );

  static bool _isValidPayloadJson(Object? decoded) =>
      decoded is Map && decoded['projects'] is List;

  final Directory? rootDirectory;
  final LocalMediaMetadataRepository? _mediaMetadataRepository;
  final PlaybackSessionService? _playbackSession;
  final AudioPathCanonicalizer? _pathCanonicalizer;
  final void Function(Object error, StackTrace stackTrace)? _onAutoLinkError;

  final Map<String, ProjectManifest> _projects = <String, ProjectManifest>{};

  /// Records the store is known to hold on disk. Advanced only after a write
  /// succeeds; a failed write returns memory to these records.
  final Map<String, ProjectManifest> _committed = <String, ProjectManifest>{};
  Future<void>? _loadFuture;
  final SerialWriteQueue _writes = SerialWriteQueue();

  /// [onAutoLinkError] observes a best-effort background association failure
  /// after the project has been saved. It does not change the save result.
  FileProjectRepository({
    this.rootDirectory,
    LocalMediaMetadataRepository? mediaMetadataRepository,
    PlaybackSessionService? playbackSession,
    AudioPathCanonicalizer? pathCanonicalizer,
    void Function(Object error, StackTrace stackTrace)? onAutoLinkError,
  }) : _mediaMetadataRepository = mediaMetadataRepository,
       _playbackSession = playbackSession,
       _pathCanonicalizer = pathCanonicalizer,
       _onAutoLinkError = onAutoLinkError;

  Future<void> _ensureLoaded() {
    final existing = _loadFuture;
    if (existing != null) return existing;

    late final Future<void> load;
    load = _load().then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_loadFuture, load)) _loadFuture = null;
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    _loadFuture = load;
    return load;
  }

  Future<Directory> _dataDirectory() async {
    if (rootDirectory != null) {
      await rootDirectory!.create(recursive: true);
      return rootDirectory!;
    }
    final support = await getApplicationSupportDirectory();
    final directory = Directory(
      '${support.path}${Platform.pathSeparator}LyricForge${Platform.pathSeparator}Data',
    );
    await directory.create(recursive: true);
    return directory;
  }

  Future<File> _storeFile() async {
    final directory = await _dataDirectory();
    return File('${directory.path}${Platform.pathSeparator}projects.json');
  }

  Future<void> _load() async {
    final file = await _storeFile();
    await AtomicJsonFile.recoverIfNeeded(file, validate: _isValidStoreJson);
    if (await file.exists() &&
        !await AtomicJsonFile.isValidJsonFile(
          file,
          validate: _isValidStoreJson,
        )) {
      throw FormatException(
        'The local project store is invalid and no recoverable copy is available. ${file.path}',
      );
    }
    if (!await file.exists()) return;

    try {
      final decoded = jsonDecode(await file.readAsString());
      if (!_isValidStoreJson(decoded)) {
        throw const FormatException(
          'Project store became invalid while loading',
        );
      }
      final entries = (decoded as Map)['projects'] as List;

      final loaded = <String, ProjectManifest>{};
      for (var index = 0; index < entries.length; index++) {
        final entry = entries[index];
        if (entry is! Map) {
          throw FormatException('Project record ${index + 1} is not an object');
        }
        final project = ProjectManifest.fromJson(
          Map<String, dynamic>.from(entry),
        );
        if (loaded.containsKey(project.id)) {
          throw FormatException(
            'Project record ${index + 1} has a duplicate ID',
          );
        }
        loaded[project.id] = project;
      }
      _projects.addAll(loaded);
      _committed.addAll(loaded);
    } catch (error) {
      throw ProjectRepositoryException(
        'Failed to restore local projects',
        cause: error is Exception ? error : Exception(error.toString()),
      );
    }
  }

  /// Encodes the whole store. Throws [ProjectRepositoryException] when a value
  /// cannot be written as JSON, so callers can refuse a change before it
  /// reaches memory.
  String _encode(Iterable<ProjectManifest> projects) {
    try {
      return const JsonEncoder.withIndent('  ').convert({
        'version': _schemaVersion,
        'projects': projects
            .map((project) => project.toJson())
            .toList(growable: false),
      });
    } on JsonUnsupportedObjectError catch (error) {
      throw ProjectRepositoryException(
        'A project contains a value that cannot be saved as JSON',
        cause: Exception(error.toString()),
      );
    }
  }

  /// Writes one record change on top of the committed store. The store is
  /// encoded inside the queue, so an earlier write that failed cannot leak its
  /// unsaved record into this one, and the committed copy advances only when
  /// the write succeeds.
  Future<void> _writeChange(String id, ProjectManifest? next) {
    return _writes.run(() async {
      final snapshot = Map<String, ProjectManifest>.of(_committed);
      if (next == null) {
        snapshot.remove(id);
      } else {
        snapshot[id] = next;
      }
      final payload = _encode(snapshot.values);
      final file = await _storeFile();
      await AtomicJsonFile.write(file, payload, validate: _isValidStoreJson);
      _committed
        ..clear()
        ..addAll(snapshot);
    });
  }

  /// Returns [id] to its last committed record after a failed write. A later
  /// change that already replaced [attempted] in memory is left alone.
  void _revertMemory(String id, ProjectManifest? attempted) {
    if (!identical(_projects[id], attempted)) return;
    final committed = _committed[id];
    if (committed == null) {
      _projects.remove(id);
    } else {
      _projects[id] = committed;
    }
  }

  @override
  Future<List<ProjectManifest>> getAllProjects() async {
    await _ensureLoaded();
    final projects = _projects.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return projects;
  }

  @override
  Future<ProjectManifest?> getProjectById(String id) async {
    await _ensureLoaded();
    return _projects[id];
  }

  @override
  Future<ProjectManifest> createProject({
    required String name,
    String? artist,
    String? album,
  }) async {
    await _ensureLoaded();
    final now = DateTime.now();
    var id = now.microsecondsSinceEpoch.toString();
    while (_projects.containsKey(id)) {
      id = (int.parse(id) + 1).toString();
    }
    final project = ProjectManifest(
      id: id,
      name: name,
      artist: artist,
      album: album,
      createdAt: now,
      updatedAt: now,
    );
    // Encoding validates the record before memory changes.
    _encode([project]);
    _projects[project.id] = project;
    try {
      await _writeChange(project.id, project);
    } catch (_) {
      _revertMemory(project.id, project);
      rethrow;
    }
    return project;
  }

  @override
  Future<ProjectManifest> updateProject(ProjectManifest project) =>
      _writeProject(project);

  @override
  Future<ProjectManifest> updateProjectIfUnchanged(
    ProjectManifest project, {
    required int expectedRevision,
  }) => _writeProject(project, expectedRevision: expectedRevision);

  Future<ProjectManifest> _writeProject(
    ProjectManifest project, {
    int? expectedRevision,
  }) async {
    await _ensureLoaded();
    final oldProject = _projects[project.id];
    if (oldProject == null) {
      if (expectedRevision != null) {
        throw const ProjectUpdateConflictException(currentProject: null);
      }
      throw ProjectRepositoryException('Project not found: ${project.id}');
    }
    if (expectedRevision != null && oldProject.revision != expectedRevision) {
      throw ProjectUpdateConflictException(currentProject: oldProject);
    }

    // Compare and replace without yielding between the revision check and the
    // in-memory write. Concurrent callers therefore cannot both claim the same
    // expected revision in this single-isolate repository.
    final updated = project.copyWith(
      updatedAt: DateTime.now(),
      revision: oldProject.revision + 1,
    );
    // Encode before committing. A value that cannot be written used to land
    // in memory first: the save failed, yet the in-memory revision moved on,
    // so the editor's next save met a phantom conflict and every later save
    // of any project failed on the same unencodable value.
    _encode([updated]);
    _projects[project.id] = updated;
    try {
      await _writeChange(project.id, updated);
    } catch (_) {
      // Roll back to the last durable record, not to the record this save
      // started from: an overlapping save may have been in flight meanwhile.
      _revertMemory(project.id, updated);
      rethrow;
    }

    // Auto-link to local song metadata and the playback queue the very first
    // time lyrics appear, so editor/import saves benefit from the same
    // association the transcription workflow gets.
    final mediaMetadataRepository = _mediaMetadataRepository;
    final playbackSession = _playbackSession;
    final pathCanonicalizer = _pathCanonicalizer;
    final audioAsset = updated.audioAsset;
    if (oldProject.lyricDocument == null &&
        updated.lyricDocument != null &&
        audioAsset != null &&
        mediaMetadataRepository != null &&
        playbackSession != null &&
        pathCanonicalizer != null) {
      unawaited(
        linkPlaybackLyricsProject(
          audioPath: audioAsset.originalPath,
          projectId: updated.id,
          metadataRepository: mediaMetadataRepository,
          playbackSession: playbackSession,
          pathCanonicalizer: pathCanonicalizer,
        ).catchError(_reportAutoLinkError),
      );
    }

    return updated;
  }

  void _reportAutoLinkError(Object error, StackTrace stackTrace) {
    appLog.warning(
      'project',
      'Background lyric association or queue update failed after project save',
      error: error,
      stackTrace: stackTrace,
    );
    try {
      _onAutoLinkError?.call(error, stackTrace);
    } catch (callbackError, callbackStackTrace) {
      appLog.error(
        'project',
        'Background lyric association error callback failed',
        error: callbackError,
        stackTrace: callbackStackTrace,
      );
    }
  }

  @override
  Future<ProjectManifest> restoreProject(ProjectManifest project) async {
    await _ensureLoaded();
    if (_projects.containsKey(project.id)) {
      throw ProjectRepositoryException('Project exists: ${project.id}');
    }
    _encode([project]);
    _projects[project.id] = project;
    try {
      await _writeChange(project.id, project);
    } catch (_) {
      _revertMemory(project.id, project);
      rethrow;
    }
    return project;
  }

  @override
  Future<void> deleteProject(String id) async {
    await _ensureLoaded();
    _projects.remove(id);
    try {
      await _writeChange(id, null);
    } catch (_) {
      // A failed delete must not hide a project that is still on disk.
      _revertMemory(id, null);
      rethrow;
    }
  }

  @override
  Future<List<ProjectManifest>> getRecentProjects({int limit = 10}) async {
    final projects = await getAllProjects();
    return projects.take(limit).toList(growable: false);
  }
}
