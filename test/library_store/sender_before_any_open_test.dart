import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

String get _dartSdk {
  final parts = p.split(p.dirname(Platform.resolvedExecutable));
  final cache = parts.lastIndexOf('cache');
  return p.joinAll([...parts.take(cache + 1), 'dart-sdk']);
}

final class _Calls extends RecursiveAstVisitor<void> {
  final calls = <MethodInvocation>[];
  final waits = <AwaitExpression>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    calls.add(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitAwaitExpression(AwaitExpression node) {
    waits.add(node);
    super.visitAwaitExpression(node);
  }
}

FunctionBody _bodyOf(AstNode node) =>
    node.thisOrAncestorOfType<FunctionBody>()!;

String? _classOf(AstNode node) =>
    node.thisOrAncestorOfType<ClassDeclaration>()?.name.lexeme;

void main() {
  test(
      'the app starts its cloud sender before anything can open a strategy: '
      'the library\'s move into the store, which waits for the store to open, '
      'is awaited before runApp; nothing is awaited between runApp and '
      'beginCloudSender; and launch arguments and links are handled only by '
      'the app\'s widget', () async {
    final path = p.normalize(p.join(Directory.current.path, 'lib/main.dart'));
    final collection = AnalysisContextCollection(
      includedPaths: [path],
      sdkPath: _dartSdk,
    );
    final unit = collection.contextFor(path).currentSession.getParsedUnit(path);
    if (unit is! ParsedUnitResult) fail('lib/main.dart did not parse: $unit');
    final found = _Calls();
    unit.unit.accept(found);

    MethodInvocation only(String name) =>
        found.calls.where((call) => call.methodName.name == name).single;
    final move = only('openLibraryOnStore');
    final run = only('runApp');
    final sender = only('beginCloudSender');
    final body = _bodyOf(run);

    expect(move.parent, isA<AwaitExpression>());
    expect(_bodyOf(move), same(body));
    expect(_bodyOf(sender), same(body));
    expect(move.offset, lessThan(run.offset));
    expect(run.end, lessThan(sender.offset));
    expect(
      [
        for (final wait in found.waits)
          if (identical(_bodyOf(wait), body) &&
              wait.offset > run.end &&
              wait.offset < sender.offset)
            wait.toSource(),
      ],
      isEmpty,
    );

    for (final name in [
      '_handleIncomingArguments',
      '_handleIncomingUri',
      'handleIncomingUri',
    ]) {
      final calls =
          found.calls.where((call) => call.methodName.name == name).toList();
      expect(calls, isNotEmpty, reason: name);
      for (final call in calls) {
        expect(_classOf(call), '_MyAppState', reason: call.toSource());
      }
    }
  });
}
