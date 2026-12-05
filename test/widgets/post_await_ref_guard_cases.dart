import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _refMethods = {'read', 'invalidate', 'refresh', 'listenManual', 'watch'};

List<String> findPostAwaitRefViolations(
  String source, {
  required String path,
}) {
  final parsed = parseString(content: source, path: path, throwIfDiagnostics: false);
  final finder = _UiFileVisitor(path, parsed.lineInfo);
  parsed.unit.accept(finder);
  return finder.violations;
}

List<File> _libDartFiles() {
  final files = <File>[];
  final root = Directory('lib');
  if (!root.existsSync()) return files;
  for (final entity in root.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final rel = p.split(entity.path).join('/');
    if (rel.endsWith('.g.dart') ||
        rel.startsWith('lib/l10n/') ||
        rel.startsWith('lib/dev/')) {
      continue;
    }
    files.add(entity);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  return files;
}

void main() {
  test('UI async handlers check mounted before ref or setState after await', () {
    final violations = <String>[];
    for (final file in _libDartFiles()) {
      final rel = p.split(file.path).join('/');
      violations.addAll(
        findPostAwaitRefViolations(file.readAsStringSync(), path: rel),
      );
    }
    expect(
      violations,
      isEmpty,
      reason:
          'Read ref / l10n before await or check mounted / context.mounted after await before using WidgetRef or setState:\n'
          '${violations.join('\n')}',
    );
  });

  test('catches unguarded ref.read and setState after await across control flow', () {
    const sample = '''
class _DemoState extends ConsumerState<Demo> {
  Future<void> badAfterAwait() async {
    await doWork();
    ref.read(someProvider);
  }

  Future<void> badInCatch() async {
    try {
      await doWork();
    } catch (_) {
      ref.read(l10nProvider);
    }
    if (!mounted) return;
  }

  Future<void> badSetState() async {
    await doWork();
    setState(() {});
  }

  Future<void> goodGuarded() async {
    final l10n = ref.read(l10nProvider);
    try {
      await doWork();
    } catch (_) {
      use(l10n);
    }
    if (!mounted) return;
    ref.read(someProvider);
    setState(() {});
  }

  Future<void> goodIfMounted() async {
    await doWork();
    if (mounted) {
      ref.read(someProvider);
      setState(() {});
    }
  }
}

Future<void> badTopLevel(BuildContext context, WidgetRef ref) async {
  await showDialog(context: context);
  ref.read(someProvider);
}

Future<void> goodTopLevel(BuildContext context, WidgetRef ref) async {
  await showDialog(context: context);
  if (!context.mounted) return;
  ref.read(someProvider);
}
''';
    final found = findPostAwaitRefViolations(sample, path: 'sample.dart');
    expect(found, hasLength(4));
    expect(found[0], contains('ref.read'));
    expect(found[1], contains('ref.read'));
    expect(found[2], contains('setState'));
    expect(found[3], contains('ref.read'));
  });

  test('catches loop conditions, for updaters, and exiting catch into finally',
      () {
    const sample = '''
class _LoopAndFinallyState extends ConsumerState<Demo> {
  Future<void> badWhileCondition() async {
    while (ref.read(someProvider).ready) {
      await doWork();
    }
  }

  Future<void> goodWhileCondition() async {
    while (mounted && ref.read(someProvider).ready) {
      await doWork();
    }
  }

  Future<void> badForConditionAndUpdater() async {
    for (var i = 0; ref.read(someProvider).more(i); ref.read(someProvider).step(i)) {
      await doWork();
    }
  }

  Future<void> badCatchReturnFinally() async {
    try {
      syncWork();
    } catch (_) {
      await doWork();
      return;
    } finally {
      ref.read(someProvider);
    }
  }

  Future<void> badSwitchBreak(int value) async {
    switch (value) {
      case 0:
        await doWork();
        break;
    }
    ref.read(someProvider);
  }
}
''';
    final found = findPostAwaitRefViolations(sample, path: 'loops.dart');
    expect(found, hasLength(5));
    expect(found[0], contains('loops.dart:3'));
    expect(found[1], contains('loops.dart:15'));
    expect(found[2], contains('loops.dart:15'));
    expect(found[3], contains('loops.dart:27'));
    expect(found[4], contains('loops.dart:37'));
  });
}

final class _UiFileVisitor extends RecursiveAstVisitor<void> {
  _UiFileVisitor(this.path, this.lineInfo);

  final String path;
  final dynamic lineInfo;
  final List<String> violations = [];

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final superName = node.extendsClause?.superclass.name2.lexeme;
    final isConsumerState = superName == 'ConsumerState';
    final isState = superName == 'State' || isConsumerState;
    final isConsumerWidget = superName == 'ConsumerWidget';
    if (!isState && !isConsumerWidget) {
      super.visitClassDeclaration(node);
      return;
    }

    final mountedPredicates = isState ? _collectMountedPredicates(node) : <String>{};
    for (final member in node.members) {
      if (member is MethodDeclaration) {
        final refParams = _widgetRefParams(member.parameters);
        final hasRef = isConsumerState || refParams.isNotEmpty;
        final refNames = {
          if (isConsumerState) 'ref',
          ...refParams,
        };
        _analyzeCallable(
          member.body,
          checkRef: hasRef,
          refNames: refNames,
          checkSetState: isState,
          mountedPredicates: mountedPredicates,
        );
      }
    }
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final refParams = _widgetRefParams(node.functionExpression.parameters);
    if (refParams.isNotEmpty) {
      _analyzeCallable(
        node.functionExpression.body,
        checkRef: true,
        refNames: refParams,
        checkSetState: false,
        mountedPredicates: const {},
      );
    } else {
      super.visitFunctionDeclaration(node);
    }
  }

  void _analyzeCallable(
    FunctionBody body, {
    required bool checkRef,
    required Set<String> refNames,
    required bool checkSetState,
    required Set<String> mountedPredicates,
  }) {
    if (!checkRef && !checkSetState) return;
    final analyzer = _FunctionAnalyzer(
      path: path,
      lineInfo: lineInfo,
      violations: violations,
      checkRef: checkRef,
      refNames: refNames,
      checkSetState: checkSetState,
      mountedPredicates: mountedPredicates,
    );
    analyzer.visitRootBody(body);
  }
}

Set<String> _widgetRefParams(FormalParameterList? params) {
  if (params == null) return const {};
  final names = <String>{};
  for (final param in params.parameters) {
    final inner = param is DefaultFormalParameter ? param.parameter : param;
    if (inner is SimpleFormalParameter) {
      final typeName = inner.type is NamedType
          ? (inner.type! as NamedType).name2.lexeme
          : null;
      final name = inner.name?.lexeme;
      if (typeName == 'WidgetRef' && name != null) {
        names.add(name);
      }
    }
  }
  return names;
}

Set<String> _collectMountedPredicates(ClassDeclaration node) {
  final direct = <String>{};
  for (final member in node.members) {
    if (member is MethodDeclaration) {
      final body = member.body;
      if (body is ExpressionFunctionBody &&
          _guaranteesMounted(body.expression, const {}, const {'ref'})) {
        direct.add(member.name.lexeme);
      }
    }
  }
  return direct;
}

bool _guaranteesMounted(
  Expression expr,
  Set<String> predicates,
  Set<String> refNames,
) {
  if (expr is ParenthesizedExpression) {
    return _guaranteesMounted(expr.expression, predicates, refNames);
  }
  if (expr is SimpleIdentifier) {
    return expr.name == 'mounted';
  }
  if (expr is PrefixedIdentifier) {
    return expr.prefix.name == 'context' && expr.identifier.name == 'mounted';
  }
  if (expr is PropertyAccess && expr.propertyName.name == 'mounted') {
    final target = expr.target;
    if (target is ThisExpression) return true;
    if (target is PrefixedIdentifier) {
      return target.identifier.name == 'context' &&
          refNames.contains(target.prefix.name);
    }
    if (target is PropertyAccess) {
      return target.target is ThisExpression &&
          target.propertyName.name == 'context';
    }
    return false;
  }
  if (expr is MethodInvocation && expr.target == null) {
    return predicates.contains(expr.methodName.name);
  }
  if (expr is BinaryExpression &&
      expr.operator.type == TokenType.AMPERSAND_AMPERSAND) {
    return _guaranteesMounted(expr.leftOperand, predicates, refNames) ||
        _guaranteesMounted(expr.rightOperand, predicates, refNames);
  }
  return false;
}

bool _guaranteesUnmounted(
  Expression expr,
  Set<String> predicates,
  Set<String> refNames,
) {
  if (expr is ParenthesizedExpression) {
    return _guaranteesUnmounted(expr.expression, predicates, refNames);
  }
  if (expr is PrefixExpression && expr.operator.type == TokenType.BANG) {
    return _guaranteesMounted(expr.operand, predicates, refNames);
  }
  if (expr is BinaryExpression && expr.operator.type == TokenType.BAR_BAR) {
    return _guaranteesUnmounted(expr.leftOperand, predicates, refNames) ||
        _guaranteesUnmounted(expr.rightOperand, predicates, refNames);
  }
  return false;
}

bool _alwaysExits(Statement stmt, {bool breakExits = true}) {
  if (stmt is ReturnStatement) {
    return true;
  }
  if (breakExits && (stmt is BreakStatement || stmt is ContinueStatement)) {
    return true;
  }
  if (stmt is ExpressionStatement && stmt.expression is ThrowExpression) {
    return true;
  }
  if (stmt is Block) {
    return stmt.statements.any((s) => _alwaysExits(s, breakExits: breakExits));
  }
  if (stmt is IfStatement) {
    return stmt.elseStatement != null &&
        _alwaysExits(stmt.thenStatement, breakExits: breakExits) &&
        _alwaysExits(stmt.elseStatement!, breakExits: breakExits);
  }
  return false;
}

final class _FunctionAnalyzer {
  _FunctionAnalyzer({
    required this.path,
    required this.lineInfo,
    required this.violations,
    required this.checkRef,
    required this.refNames,
    required this.checkSetState,
    required Set<String> mountedPredicates,
  }) : _mountedPredicates = {...mountedPredicates};

  final String path;
  final dynamic lineInfo;
  final List<String> violations;
  final bool checkRef;
  final Set<String> refNames;
  final bool checkSetState;
  final Set<String> _mountedPredicates;
  final Set<int> _reportedOffsets = {};

  void visitRootBody(FunctionBody body) {
    if (body.isAsynchronous && !body.isGenerator) {
      _walkBody(body, false);
    } else {
      _scanNestedFunctions(body);
    }
  }

  bool _walkBody(FunctionBody body, bool mayBeUnmounted) {
    if (body is BlockFunctionBody) {
      return _walkBlock(body.block, mayBeUnmounted);
    }
    if (body is ExpressionFunctionBody) {
      return _walkExpr(body.expression, mayBeUnmounted);
    }
    return mayBeUnmounted;
  }

  void _scanNestedFunctions(AstNode node) {
    node.visitChildren(_NestedFunctionScanner(this));
  }

  void _visitNestedFunction(FunctionExpression fn) {
    final extraRefs = _widgetRefParams(fn.parameters);
    final nested = _FunctionAnalyzer(
      path: path,
      lineInfo: lineInfo,
      violations: violations,
      checkRef: checkRef || extraRefs.isNotEmpty,
      refNames: {...refNames, ...extraRefs},
      checkSetState: checkSetState,
      mountedPredicates: _mountedPredicates,
    );
    nested.visitRootBody(fn.body);
  }

  bool _walkBlock(Block block, bool mayBeUnmounted) {
    var state = mayBeUnmounted;
    for (final stmt in block.statements) {
      if (stmt is FunctionDeclarationStatement) {
        final decl = stmt.functionDeclaration;
        final body = decl.functionExpression.body;
        if (body is ExpressionFunctionBody &&
            _guaranteesMounted(body.expression, _mountedPredicates, refNames)) {
          _mountedPredicates.add(decl.name.lexeme);
        }
        _visitNestedFunction(decl.functionExpression);
        continue;
      }
      state = _walkStatement(stmt, state);
    }
    return state;
  }

  bool _walkStatement(Statement stmt, bool mayBeUnmounted) {
    if (stmt is Block) {
      return _walkBlock(stmt, mayBeUnmounted);
    }
    if (stmt is ExpressionStatement) {
      return _walkExpr(stmt.expression, mayBeUnmounted);
    }
    if (stmt is VariableDeclarationStatement) {
      var state = mayBeUnmounted;
      for (final variable in stmt.variables.variables) {
        if (variable.initializer != null) {
          state = _walkExpr(variable.initializer!, state);
        }
      }
      return state;
    }
    if (stmt is ReturnStatement) {
      return stmt.expression == null
          ? mayBeUnmounted
          : _walkExpr(stmt.expression!, mayBeUnmounted);
    }
    if (stmt is AssertStatement) {
      var state = _walkExpr(stmt.condition, mayBeUnmounted);
      if (stmt.message != null) {
        state = _walkExpr(stmt.message!, state);
      }
      return state;
    }
    if (stmt is IfStatement) {
      final condAfter = _walkExpr(stmt.expression, mayBeUnmounted);
      final condExpr = stmt.expression;
      final thenEntry =
          _guaranteesMounted(condExpr, _mountedPredicates, refNames)
              ? false
              : condAfter;
      final elseEntry =
          _guaranteesUnmounted(condExpr, _mountedPredicates, refNames)
              ? false
              : condAfter;

      final thenAfter = _walkStatement(stmt.thenStatement, thenEntry);
      final thenExits = _alwaysExits(stmt.thenStatement);

      if (stmt.elseStatement == null) {
        if (thenExits &&
            _guaranteesUnmounted(condExpr, _mountedPredicates, refNames)) {
          return false;
        }
        return thenExits ? condAfter : (condAfter || thenAfter);
      }

      final elseAfter = _walkStatement(stmt.elseStatement!, elseEntry);
      final elseExits = _alwaysExits(stmt.elseStatement!);
      if (thenExits && !elseExits) return elseAfter;
      if (elseExits && !thenExits) return thenAfter;
      return thenAfter || elseAfter;
    }
    if (stmt is TryStatement) {
      final tryAfter = _walkBlock(stmt.body, mayBeUnmounted);
      final anyAwaitInTry = mayBeUnmounted || _containsAwait(stmt.body);
      var catchAfter = false;
      var anyCatchFallsThrough = false;
      var anyAwaitInCatch = false;
      for (final clause in stmt.catchClauses) {
        final after = _walkBlock(clause.body, anyAwaitInTry);
        if (after || _containsAwait(clause.body)) {
          anyAwaitInCatch = true;
        }
        if (!_alwaysExits(clause.body)) {
          anyCatchFallsThrough = true;
          catchAfter = catchAfter || after;
        }
      }
      var merged = _alwaysExits(stmt.body)
          ? (anyCatchFallsThrough ? catchAfter : anyAwaitInTry)
          : (tryAfter || catchAfter);
      if (stmt.finallyBlock != null) {
        final finallyEntry = anyAwaitInTry || anyAwaitInCatch || merged;
        merged = _walkBlock(stmt.finallyBlock!, finallyEntry);
      }
      return merged;
    }
    if (stmt is SwitchStatement) {
      var state = _walkExpr(stmt.expression, mayBeUnmounted);
      var out = state;
      for (final member in stmt.members) {
        var branch = state;
        for (final s in member.statements) {
          branch = _walkStatement(s, branch);
        }
        if (!member.statements.any((s) => _alwaysExits(s, breakExits: false))) {
          out = out || branch;
        }
      }
      return out;
    }
    if (stmt is ForStatement) {
      var initState = mayBeUnmounted;
      final parts = stmt.forLoopParts;
      var condAfter = initState;
      if (parts is ForEachParts) {
        initState = _walkExpr(parts.iterable, initState);
        condAfter = initState;
      } else if (parts is ForParts) {
        if (parts is ForPartsWithDeclarations) {
          for (final v in parts.variables.variables) {
            if (v.initializer != null) {
              initState = _walkExpr(v.initializer!, initState);
            }
          }
        } else if (parts is ForPartsWithExpression &&
            parts.initialization != null) {
          initState = _walkExpr(parts.initialization!, initState);
        }
        condAfter = parts.condition != null
            ? _walkExpr(parts.condition!, initState)
            : initState;
      }
      final bodyEntry = parts is ForParts &&
              parts.condition != null &&
              _guaranteesMounted(parts.condition!, _mountedPredicates, refNames)
          ? false
          : condAfter;
      final bodyAfter = _walkStatement(stmt.body, bodyEntry);
      var loopAfter = bodyAfter;
      if (parts is ForParts) {
        for (final updater in parts.updaters) {
          loopAfter = _walkExpr(updater, loopAfter);
        }
      }
      if (loopAfter && !initState) {
        var secondBodyEntry = true;
        if (parts is ForParts && parts.condition != null) {
          final secondCond = _walkExpr(parts.condition!, true);
          secondBodyEntry =
              _guaranteesMounted(parts.condition!, _mountedPredicates, refNames)
                  ? false
                  : secondCond;
        }
        final secondBodyAfter = _walkStatement(stmt.body, secondBodyEntry);
        if (parts is ForParts) {
          var secondUpdater = secondBodyAfter;
          for (final updater in parts.updaters) {
            secondUpdater = _walkExpr(updater, secondUpdater);
          }
          loopAfter = loopAfter || secondUpdater;
        }
      }
      return condAfter || loopAfter;
    }
    if (stmt is WhileStatement) {
      final condAfter = _walkExpr(stmt.condition, mayBeUnmounted);
      final bodyEntry =
          _guaranteesMounted(stmt.condition, _mountedPredicates, refNames)
              ? false
              : condAfter;
      final bodyAfter = _walkStatement(stmt.body, bodyEntry);
      if (bodyAfter && !mayBeUnmounted) {
        final secondCond = _walkExpr(stmt.condition, true);
        final secondBodyEntry =
            _guaranteesMounted(stmt.condition, _mountedPredicates, refNames)
                ? false
                : secondCond;
        _walkStatement(stmt.body, secondBodyEntry);
      }
      return condAfter || bodyAfter;
    }
    if (stmt is DoStatement) {
      final bodyAfter = _walkStatement(stmt.body, mayBeUnmounted);
      final condAfter = _walkExpr(stmt.condition, bodyAfter);
      if (condAfter && !mayBeUnmounted) {
        final secondBodyEntry =
            _guaranteesMounted(stmt.condition, _mountedPredicates, refNames)
                ? false
                : true;
        final secondBodyAfter = _walkStatement(stmt.body, secondBodyEntry);
        _walkExpr(stmt.condition, secondBodyAfter);
      }
      return condAfter;
    }
    if (stmt is LabeledStatement) {
      return _walkStatement(stmt.statement, mayBeUnmounted);
    }
    _scanNestedFunctions(stmt);
    return mayBeUnmounted;
  }

  bool _walkExpr(Expression expr, bool mayBeUnmounted) {
    if (expr is FunctionExpression) {
      _visitNestedFunction(expr);
      return mayBeUnmounted;
    }
    if (expr is AwaitExpression) {
      _walkExpr(expr.expression, mayBeUnmounted);
      return true;
    }
    if (expr is ParenthesizedExpression) {
      return _walkExpr(expr.expression, mayBeUnmounted);
    }
    if (expr is MethodInvocation) {
      var state = mayBeUnmounted;
      if (expr.target != null) {
        state = _walkExpr(expr.target!, state);
      }
      for (final arg in expr.argumentList.arguments) {
        state = _walkExpr(arg, state);
      }
      _checkInvocation(expr, state);
      return state;
    }
    if (expr is BinaryExpression) {
      final leftState = _walkExpr(expr.leftOperand, mayBeUnmounted);
      if (expr.operator.type == TokenType.AMPERSAND_AMPERSAND) {
        final rightEntry =
            _guaranteesMounted(expr.leftOperand, _mountedPredicates, refNames)
                ? false
                : leftState;
        final rightState = _walkExpr(expr.rightOperand, rightEntry);
        return leftState || rightState;
      }
      if (expr.operator.type == TokenType.BAR_BAR) {
        final rightEntry =
            _guaranteesUnmounted(expr.leftOperand, _mountedPredicates, refNames)
                ? false
                : leftState;
        final rightState = _walkExpr(expr.rightOperand, rightEntry);
        return leftState || rightState;
      }
      return _walkExpr(expr.rightOperand, leftState);
    }
    if (expr is ConditionalExpression) {
      final condState = _walkExpr(expr.condition, mayBeUnmounted);
      final thenEntry =
          _guaranteesMounted(expr.condition, _mountedPredicates, refNames)
              ? false
              : condState;
      final elseEntry =
          _guaranteesUnmounted(expr.condition, _mountedPredicates, refNames)
              ? false
              : condState;
      final thenState = _walkExpr(expr.thenExpression, thenEntry);
      final elseState = _walkExpr(expr.elseExpression, elseEntry);
      return thenState || elseState;
    }
    if (expr is AssignmentExpression) {
      final leftState = _walkExpr(expr.leftHandSide, mayBeUnmounted);
      return _walkExpr(expr.rightHandSide, leftState);
    }
    if (expr is NamedExpression) {
      return _walkExpr(expr.expression, mayBeUnmounted);
    }
    if (expr is InstanceCreationExpression) {
      var state = mayBeUnmounted;
      for (final arg in expr.argumentList.arguments) {
        state = _walkExpr(arg, state);
      }
      return state;
    }
    if (expr is FunctionExpressionInvocation) {
      var state = _walkExpr(expr.function, mayBeUnmounted);
      for (final arg in expr.argumentList.arguments) {
        state = _walkExpr(arg, state);
      }
      return state;
    }
    if (expr is SwitchExpression) {
      var state = _walkExpr(expr.expression, mayBeUnmounted);
      var out = state;
      for (final c in expr.cases) {
        final branch = _walkExpr(c.expression, state);
        out = out || branch;
      }
      return out;
    }
    if (expr is CascadeExpression) {
      var state = _walkExpr(expr.target, mayBeUnmounted);
      for (final section in expr.cascadeSections) {
        state = _walkExpr(section, state);
      }
      return state;
    }
    if (expr is PropertyAccess) {
      return expr.target == null
          ? mayBeUnmounted
          : _walkExpr(expr.target!, mayBeUnmounted);
    }
    if (expr is IndexExpression) {
      var state = expr.target == null
          ? mayBeUnmounted
          : _walkExpr(expr.target!, mayBeUnmounted);
      return _walkExpr(expr.index, state);
    }
    if (expr is PrefixExpression) {
      return _walkExpr(expr.operand, mayBeUnmounted);
    }
    if (expr is PostfixExpression) {
      return _walkExpr(expr.operand, mayBeUnmounted);
    }
    if (expr is AsExpression) {
      return _walkExpr(expr.expression, mayBeUnmounted);
    }
    if (expr is IsExpression) {
      return _walkExpr(expr.expression, mayBeUnmounted);
    }
    if (expr is ThrowExpression) {
      return _walkExpr(expr.expression, mayBeUnmounted);
    }
    if (expr is ListLiteral) {
      var state = mayBeUnmounted;
      for (final e in expr.elements) {
        state = _walkCollectionElement(e, state);
      }
      return state;
    }
    if (expr is SetOrMapLiteral) {
      var state = mayBeUnmounted;
      for (final e in expr.elements) {
        state = _walkCollectionElement(e, state);
      }
      return state;
    }
    if (expr is RecordLiteral) {
      var state = mayBeUnmounted;
      for (final f in expr.fields) {
        state = _walkExpr(f, state);
      }
      return state;
    }
    if (expr is StringInterpolation) {
      var state = mayBeUnmounted;
      for (final e in expr.elements) {
        if (e is InterpolationExpression) {
          state = _walkExpr(e.expression, state);
        }
      }
      return state;
    }
    return mayBeUnmounted;
  }

  bool _walkCollectionElement(CollectionElement element, bool mayBeUnmounted) {
    if (element is Expression) {
      return _walkExpr(element, mayBeUnmounted);
    }
    if (element is MapLiteralEntry) {
      final k = _walkExpr(element.key, mayBeUnmounted);
      return _walkExpr(element.value, k);
    }
    if (element is SpreadElement) {
      return _walkExpr(element.expression, mayBeUnmounted);
    }
    if (element is IfElement) {
      final c = _walkExpr(element.expression, mayBeUnmounted);
      final t = _walkCollectionElement(element.thenElement, c);
      final e = element.elseElement == null
          ? c
          : _walkCollectionElement(element.elseElement!, c);
      return t || e;
    }
    if (element is ForElement) {
      var state = mayBeUnmounted;
      final parts = element.forLoopParts;
      if (parts is ForEachParts) {
        state = _walkExpr(parts.iterable, state);
      } else if (parts is ForParts) {
        if (parts is ForPartsWithDeclarations) {
          for (final v in parts.variables.variables) {
            if (v.initializer != null) state = _walkExpr(v.initializer!, state);
          }
        } else if (parts is ForPartsWithExpression &&
            parts.initialization != null) {
          state = _walkExpr(parts.initialization!, state);
        }
        if (parts.condition != null) state = _walkExpr(parts.condition!, state);
      }
      return _walkCollectionElement(element.body, state);
    }
    return mayBeUnmounted;
  }

  void _checkInvocation(MethodInvocation expr, bool mayBeUnmounted) {
    if (!mayBeUnmounted) return;
    final name = expr.methodName.name;
    final target = expr.target;
    if (checkSetState && target == null && name == 'setState') {
      if (!_reportedOffsets.add(expr.offset)) return;
      final line = lineInfo.getLocation(expr.offset).lineNumber;
      violations.add('$path:$line calls setState() after await without checking mounted');
      return;
    }
    if (checkRef &&
        target is SimpleIdentifier &&
        refNames.contains(target.name) &&
        _refMethods.contains(name)) {
      if (!_reportedOffsets.add(expr.offset)) return;
      final line = lineInfo.getLocation(expr.offset).lineNumber;
      violations.add(
        '$path:$line calls ${target.name}.$name() after await without checking mounted',
      );
    }
  }
}

bool _containsAwait(AstNode node) {
  final finder = _DirectAwaitFinder();
  node.accept(finder);
  return finder.found;
}

final class _DirectAwaitFinder extends RecursiveAstVisitor<void> {
  bool found = false;

  @override
  void visitAwaitExpression(AwaitExpression node) {
    found = true;
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}

final class _NestedFunctionScanner extends RecursiveAstVisitor<void> {
  _NestedFunctionScanner(this.owner);

  final _FunctionAnalyzer owner;

  @override
  void visitFunctionExpression(FunctionExpression node) {
    owner._visitNestedFunction(node);
  }
}
