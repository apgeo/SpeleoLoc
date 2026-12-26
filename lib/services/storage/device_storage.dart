import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// What only the platform knows about this device's storage, and the one
/// switch a long download needs.
abstract interface class DeviceStorage {
  /// A folder of the app that neither backups nor a transfer to a new phone
  /// copy. Exists when this returns.
  Future<Directory> noBackupDirectory();

  /// Free bytes where [noBackupDirectory] lies, or null when the platform
  /// does not say.
  Future<int?> freeBytes();

  /// Keeps the screen from switching off, which would suspend the app and a
  /// download with it.
  Future<void> keepScreenOn(bool on);
}

/// [DeviceStorage] over the app's own platform channel. Desktop builds have
/// no such channel; they get a plain folder and no answers.
class PlatformDeviceStorage implements DeviceStorage {
  const PlatformDeviceStorage({
    required TargetPlatform platform,
    required Future<Directory> Function() supportDir,
  }) : _platform = platform,
       _supportDir = supportDir;

  static const MethodChannel channel = MethodChannel('speleoloc/storage');

  final TargetPlatform _platform;
  final Future<Directory> Function() _supportDir;

  bool get _hasChannel =>
      _platform == TargetPlatform.android || _platform == TargetPlatform.iOS;

  @override
  Future<Directory> noBackupDirectory() async {
    if (_hasChannel) {
      final path = await channel.invokeMethod<String>('noBackupDirectory');
      // No other folder may stand in for it: these files draw caves.
      if (path == null) throw const FileSystemException('no such folder');
      return Directory(path);
    }
    final folder = Directory(p.join((await _supportDir()).path, 'no_backup'));
    return folder.create(recursive: true);
  }

  @override
  Future<int?> freeBytes() async =>
      _hasChannel ? channel.invokeMethod<int>('freeBytes') : null;

  @override
  Future<void> keepScreenOn(bool on) async {
    if (_hasChannel) await channel.invokeMethod<void>('keepScreenOn', on);
  }
}
