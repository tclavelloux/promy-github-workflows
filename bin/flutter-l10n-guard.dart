// pre-commit compiles bin/<executable name>.dart, and the name has hyphens.
// ignore_for_file: file_names

import 'dart:io';

import 'package:promy_hooks/src/guard.dart';

/// Usage: `flutter-l10n-guard file.dart...`
///
/// Prints `path:line:col: hard-coded UI string '<text>'` per finding and
/// `path: cannot read (<reason>)` per unreadable file; every file is scanned.
/// Exit code: 2 if any file is unreadable, else 1 on findings, else 0.
void main(List<String> args) => exit(_run(args));

int _run(List<String> args) {
  var count = 0;
  var unreadable = false;
  for (final path in args) {
    final String source;
    try {
      source = File(path).readAsStringSync();
    } on FileSystemException catch (e) {
      stderr.writeln('$path: cannot read (${e.osError?.message ?? e.message})');
      unreadable = true;
      continue;
    } on FormatException catch (e) {
      stderr.writeln('$path: cannot read (${e.message})');
      unreadable = true;
      continue;
    }
    for (final finding in checkSource(source, path: path)) {
      stdout.writeln(finding);
      count++;
    }
  }
  if (count > 0) {
    stderr.writeln(
      'flutter-l10n-guard: $count hard-coded UI string(s). Move them to the '
      'ARB files, or mark a deliberate literal with `// l10n-ignore`.',
    );
  }
  return unreadable ? 2 : (count > 0 ? 1 : 0);
}
