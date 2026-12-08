import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

/// Constructors whose first positional argument is user-visible text.
/// Extend here to guard more widgets.
const guardedConstructors = {'Text', 'SelectableText'};

/// Named arguments that carry user-visible text on a constructor call, except
/// error types (`*Exception`, `*Error`, `*Failure`) and plain functions
/// (`Tooltip(message:)` is covered by `message`). Extend here to guard more parameters.
const guardedNamedArguments = {
  'label',
  'labelText',
  'hintText',
  'helperText',
  'errorText',
  'tooltip',
  'title',
  'subtitle',
  'content',
  'message',
  'semanticLabel',
  'text',
  'buttonText',
  'confirmText',
  'cancelText',
  'description',
  'placeholder',
  'badge',
  'semanticsLabel',
};

/// Names that are never UI text, checked before the suffix rule
/// (`FocusNode(debugLabel: ...)`). Extend here to exempt more names.
const unguardedNames = {
  'debugLabel',
  'restorationId',
  'heroTag',
  'routeName',
  'fontFamily',
  'package',
};

/// Case-sensitive camelCase suffixes that also make a name text-bearing
/// (`actionText`, `primaryButtonText`, `actionLabel`, `dialogTitle`).
/// Extend here to guard more name families.
const guardedNameSuffixes = {'Text', 'Label', 'Title'};

/// Marker that exempts a literal. Accepted on the literal's own line, alone on
/// the comment line above, or on the closing line of its argument or of the
/// next enclosing boundary (outer argument, collection element, enum constant,
/// parameter, statement or member): two levels at most, so a `dart format`
/// reflow keeps the exemption. A marker on a widget's closing line therefore
/// exempts all its direct literal arguments.
const ignoreMarker = '// l10n-ignore';

class Finding {
  Finding(this.path, this.line, this.column, this.text);

  final String path;
  final int line;
  final int column;
  final String text;

  @override
  String toString() => "$path:$line:$column: hard-coded UI string '$text'";
}

/// True for a type name; private types (`_Message`) count.
bool _isUpper(String name) {
  final bare = name.replaceFirst(RegExp(r'^_+'), '');
  return bare.isNotEmpty && bare[0] != bare[0].toLowerCase();
}

/// Error and failure types carry developer diagnostics, not UI text.
bool _isErrorType(String name) =>
    name.endsWith('Exception') ||
    name.endsWith('Error') ||
    name.endsWith('Failure');

/// Paths, URLs and asset names (no whitespace, a `/` or a file extension) are
/// identifiers, not UI text; single words like `Magasins` stay flagged.
bool _looksLikeReference(String text) =>
    !text.contains(RegExp(r'\s')) &&
    (text.contains('/') || _fileExtension.hasMatch(text));

final _fileExtension = RegExp(
  r'\.(png|jpe?g|gif|svg|webp|json|arb|dart|riv|lottie)$',
  caseSensitive: false,
);

final _letter = RegExp(r'\p{L}', unicode: true);

/// Returns the hard-coded UI strings of one Dart source, in source order.
List<Finding> checkSource(
  String source, {
  String path = '<memory>',
  Set<String> constructors = guardedConstructors,
  Set<String> namedArguments = guardedNamedArguments,
  Set<String> nameSuffixes = guardedNameSuffixes,
}) {
  final unit = parseString(
    content: source,
    path: path,
    throwIfDiagnostics: false,
  ).unit;
  final visitor = _Visitor(
    path: path,
    lines: source.split('\n'),
    lineInfo: unit.lineInfo,
    constructors: constructors,
    namedArguments: namedArguments,
    nameSuffixes: nameSuffixes,
  );
  unit.accept(visitor);
  visitor.findings.sort(
    (a, b) => a.line != b.line
        ? a.line.compareTo(b.line)
        : a.column.compareTo(b.column),
  );
  return visitor.findings;
}

class _Visitor extends RecursiveAstVisitor<void> {
  _Visitor({
    required this.path,
    required this.lines,
    required this.lineInfo,
    required this.constructors,
    required this.namedArguments,
    required this.nameSuffixes,
  });

  final String path;
  final List<String> lines;
  final LineInfo lineInfo;
  final Set<String> constructors;
  final Set<String> namedArguments;
  final Set<String> nameSuffixes;
  final findings = <Finding>[];

  // Unresolved parsing reads `Text('x')`, `m.Text('x')` and `Foo.named(...)` as
  // method calls, and `const`/`new` forms as instance creations: handle both.
  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target;
    final method = node.methodName.name;
    String callee = method;
    var named = false;
    if (target is SimpleIdentifier) {
      if (_isUpper(method)) {
        callee = method; // prefix.Type(...)
      } else if (_isUpper(target.name)) {
        callee = target.name; // Type.named(...)
        named = true;
      }
    } else if (target is PrefixedIdentifier) {
      callee = target.identifier.name; // prefix.Type.named(...)
      named = true;
    } else if (target != null) {
      callee = method; // chained call on an expression: a method
    }
    _checkArguments(callee, named, node.argumentList);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final name = node.constructorName;
    var callee = name.type.name.lexeme;
    var named = name.name != null;
    // `const Foo.named()` parses as prefix `Foo` plus type `named`.
    final prefix = name.type.importPrefix?.name.lexeme;
    if (prefix != null && _isUpper(prefix)) {
      callee = prefix;
      named = true;
    }
    _checkArguments(callee, named, node.argumentList);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitSuperConstructorInvocation(SuperConstructorInvocation node) {
    final cls = node.thisOrAncestorOfType<ClassDeclaration>();
    final callee = cls?.extendsClause?.superclass.name.lexeme ?? 'Super';
    _checkArguments(callee, node.constructorName != null, node.argumentList);
    super.visitSuperConstructorInvocation(node);
  }

  @override
  void visitRedirectingConstructorInvocation(
    RedirectingConstructorInvocation node,
  ) {
    final cls = node.thisOrAncestorOfType<ClassDeclaration>();
    final callee = cls?.namePart.typeName.lexeme ?? 'This';
    _checkArguments(callee, node.constructorName != null, node.argumentList);
    super.visitRedirectingConstructorInvocation(node);
  }

  @override
  void visitEnumConstantDeclaration(EnumConstantDeclaration node) {
    final args = node.arguments;
    if (args != null) {
      final decl = node.thisOrAncestorOfType<EnumDeclaration>();
      _checkArguments(
        decl?.namePart.typeName.lexeme ?? 'Enum',
        false,
        args.argumentList,
      );
    }
    super.visitEnumConstantDeclaration(node);
  }

  /// [callee] is the constructor's type name, or the method name of a plain
  /// call. [named] is true for a named constructor (`Text.rich`).
  void _checkArguments(String callee, bool named, ArgumentList list) {
    // Named arguments are generic names: skip plain functions and error types.
    final checkNamed = _isUpper(callee) && !_isErrorType(callee);
    var firstPositional = true;
    for (final arg in list.arguments) {
      if (arg is NamedArgument) {
        if (checkNamed && _guardedName(arg.name.lexeme)) {
          _flag(arg.argumentExpression);
        }
      } else {
        if (firstPositional && !named && constructors.contains(callee)) {
          _flag(arg.argumentExpression);
        }
        firstPositional = false;
      }
    }
  }

  bool _guardedName(String name) =>
      !unguardedNames.contains(name) &&
      (namedArguments.contains(name) ||
          nameSuffixes.any((s) => name.length > s.length && name.endsWith(s)));

  // `const P({this.label = 'x'})`: a default value is UI text when the
  // parameter is text-bearing, unless the class is an error type.
  // `const P({this.label = 'x'})`: a constructor default is UI text when the
  // parameter is text-bearing, unless the type is an error type. Defaults of
  // functions, methods and closures are not checked.
  @override
  void visitFormalParameterList(FormalParameterList node) {
    final owner = node.parent;
    if (owner is ConstructorDeclaration ||
        owner is PrimaryConstructorDeclaration) {
      final typeName = _enclosingTypeName(node);
      if (typeName == null || !_isErrorType(typeName)) {
        for (final p in node.parameters) {
          final name = p.name?.lexeme;
          final value = p.defaultClause?.value;
          if (name != null && value != null && _guardedName(name)) {
            _flag(value);
          }
        }
      }
    }
    super.visitFormalParameterList(node);
  }

  String? _enclosingTypeName(AstNode node) {
    for (AstNode? n = node; n != null; n = n.parent) {
      if (n is ClassDeclaration) return n.namePart.typeName.lexeme;
      if (n is EnumDeclaration) return n.namePart.typeName.lexeme;
      if (n is ExtensionTypeDeclaration) return n.namePart.typeName.lexeme;
    }
    return null;
  }

  // Dot shorthands (`.collapsed(hintText: 'x')`) have no known type: check
  // named arguments only, as for a named constructor.
  @override
  void visitDotShorthandInvocation(DotShorthandInvocation node) {
    _checkArguments('Dot', true, node.argumentList);
    super.visitDotShorthandInvocation(node);
  }

  @override
  void visitDotShorthandConstructorInvocation(
    DotShorthandConstructorInvocation node,
  ) {
    _checkArguments('Dot', true, node.argumentList);
    super.visitDotShorthandConstructorInvocation(node);
  }

  /// Flags every letter-bearing literal of [expr]: through parentheses, `+`
  /// concatenations, both branches of `?:`, the right side of `??` and
  /// `switch` expression arms.
  void _flag(Expression expr) {
    if (expr is ParenthesizedExpression) {
      _flag(expr.expression);
    } else if (expr is BinaryExpression &&
        (expr.operator.type == TokenType.PLUS ||
            expr.operator.type == TokenType.QUESTION_QUESTION)) {
      if (expr.operator.type == TokenType.PLUS) _flag(expr.leftOperand);
      _flag(expr.rightOperand);
    } else if (expr is ConditionalExpression) {
      _flag(expr.thenExpression);
      _flag(expr.elseExpression);
    } else if (expr is SwitchExpression) {
      for (final c in expr.cases) {
        _flag(c.expression);
      }
    } else if (expr is StringLiteral) {
      _flagLiteral(expr);
    }
  }

  void _flagLiteral(StringLiteral expr) {
    final text = _staticText(expr);
    if (!_letter.hasMatch(text) || _looksLikeReference(text)) return;
    final start = lineInfo.getLocation(expr.offset);
    final end = lineInfo.getLocation(expr.end);
    if (_ignored(start.lineNumber, end.lineNumber) || _boundaryIgnored(expr)) {
      return;
    }
    findings.add(
      Finding(path, start.lineNumber, start.columnNumber, _display(expr)),
    );
  }

  /// The marker may close the literal's own argument, or the next boundary
  /// above it (outer argument, collection element, statement, parameter).
  bool _boundaryIgnored(AstNode literal) {
    var boundaries = 0;
    AstNode node = literal;
    while (node.parent != null && boundaries < 2) {
      final parent = node.parent!;
      final isBoundary =
          parent is ArgumentList ||
          parent is ListLiteral ||
          parent is SetOrMapLiteral ||
          _isDeclarationLevel(node) ||
          node is FormalParameter;
      if (isBoundary) {
        boundaries++;
        final endLine = lineInfo.getLocation(node.end).lineNumber;
        if (_lineHasMarker(endLine)) return true;
      }
      if (_isDeclarationLevel(node)) break;
      node = parent;
    }
    return false;
  }

  bool _isDeclarationLevel(AstNode n) =>
      n is Statement ||
      n is CompilationUnitMember ||
      n is ClassMember ||
      n is EnumConstantDeclaration;

  bool _lineHasMarker(int n) =>
      n >= 1 &&
      n <= lines.length &&
      lines[n - 1].trimRight().endsWith(ignoreMarker);

  bool _ignored(int startLine, int endLine) {
    String line(int n) => n >= 1 && n <= lines.length ? lines[n - 1] : '';
    if (line(startLine).trimRight().endsWith(ignoreMarker) ||
        line(endLine).trimRight().endsWith(ignoreMarker)) {
      return true;
    }
    final above = line(startLine - 1).trim();
    return above.startsWith('//') && above.endsWith(ignoreMarker);
  }
}

/// The literal text without interpolated expressions, to test for letters.
String _staticText(StringLiteral lit) {
  if (lit is SimpleStringLiteral) return lit.value;
  if (lit is AdjacentStrings) return lit.strings.map(_staticText).join();
  if (lit is StringInterpolation) {
    return lit.elements
        .whereType<InterpolationString>()
        .map((e) => e.value)
        .join();
  }
  return '';
}

/// The literal as shown in a finding, interpolations kept as written.
String _display(StringLiteral lit) {
  String text;
  if (lit is SimpleStringLiteral) {
    text = lit.value;
  } else if (lit is AdjacentStrings) {
    text = lit.strings.map(_display).join();
  } else if (lit is StringInterpolation) {
    text = lit.elements.map((e) {
      if (e is InterpolationString) return e.value;
      if (e is InterpolationExpression) return '\${${e.expression.toSource()}}';
      return '';
    }).join();
  } else {
    text = lit.toSource();
  }
  return text.replaceAll('\n', r'\n');
}
