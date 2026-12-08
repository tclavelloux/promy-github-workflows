import 'package:promy_hooks/src/guard.dart';
import 'package:test/test.dart';

List<String> run(String body) =>
    checkSource(body).map((f) => f.toString()).toList();

void main() {
  group('flags', () {
    test('Text with a simple literal, with line, column and text', () {
      expect(run("Widget w() => Text('Bonjour');"), [
        "<memory>:1:20: hard-coded UI string 'Bonjour'",
      ]);
    });

    test('const Text, SelectableText and double quotes', () {
      expect(run("var a = const Text('Salut');"), hasLength(1));
      expect(run("var a = SelectableText(\"Salut\");"), hasLength(1));
    });

    test('named arguments', () {
      expect(run("var a = InputDecoration(hintText: 'x y');"), hasLength(1));
      expect(run("var a = Tooltip(message: 'Aide');"), hasLength(1));
      expect(run("var a = Foo(semanticLabel: 'Fermer');"), hasLength(1));
    });

    test('every configured named argument', () {
      for (final name in guardedNamedArguments) {
        expect(run("var a = Foo($name: 'Texte');"), hasLength(1), reason: name);
      }
    });

    test('adjacent strings', () {
      expect(run("var a = Text('Bon' 'jour');"), [
        "<memory>:1:14: hard-coded UI string 'Bonjour'",
      ]);
    });

    test('interpolation with letters in the static part', () {
      expect(run(r"var a = Text('$count articles');"), [
        r"<memory>:1:14: hard-coded UI string '${count} articles'",
      ]);
    });

    test('accented and non-latin letters', () {
      expect(run("var a = Text('é');"), hasLength(1));
      expect(run("var a = Text('日本');"), hasLength(1));
    });

    test('nested widgets and findings sorted by position', () {
      final out = run('''
var a = Column(children: [
  Text('Un'),
  Row(children: [Text('Deux', key: Key('k'))]),
]);
''');
      expect(out, hasLength(2));
      expect(out.first, contains(':2:8:'));
      expect(out.last, contains(':3:'));
    });

    test('named constructors and import prefixes, const or not', () {
      expect(
        run("var a = InputDecoration.collapsed(hintText: 'x y');"),
        hasLength(1),
      );
      expect(
        run("var a = IconButton.filled(tooltip: 'Fermer');"),
        hasLength(1),
      );
      expect(
        run("var a = const InputDecoration.collapsed(hintText: 'x y');"),
        hasLength(1),
      );
      expect(run("var a = m.Text('Bonjour');"), hasLength(1));
      expect(run("var a = m.Foo.named(label: 'Bonjour');"), hasLength(1));
    });

    test('conditional branches and ?? fallbacks', () {
      expect(
        run("var a = Text(loading ? 'Connexion...' : 'Se connecter');"),
        hasLength(2),
      );
      expect(run("var a = Foo(label: cond ? 'a' : 'b');"), hasLength(2));
      expect(run("var a = Text(name ?? 'Utilisateur');"), hasLength(1));
      expect(run("var a = Text(cond ? kA : (x ?? 'ok'));"), hasLength(1));
    });

    test('switch expression arms', () {
      expect(
        run("var a = Text(switch (k) { A() => 'Un', _ => 'Deux' });"),
        hasLength(2),
      );
    });

    test('default values of text-bearing parameters', () {
      expect(
        run(
          "class P { const P({this.label = 'Password'}); final String label; }",
        ),
        hasLength(1),
      );
      expect(
        run("class P { const P({this.seeAllText = 'See All'}); }"),
        hasLength(1),
      );
      expect(
        run("class P { const P({String title = 'Bonjour'}); }"),
        hasLength(1),
      );
      expect(run("class P { const P([this.label = 'x y']); }"), hasLength(1));
    });

    test(
      'static calls on a capitalised name are treated like constructors',
      () {
        expect(
          run("var a = AppLogger.info(message: 'Bonjour');"),
          hasLength(1),
        );
      },
    );

    test('dot shorthand named arguments', () {
      expect(
        run("InputDecoration d = .collapsed(hintText: 'x y');"),
        hasLength(1),
      );
      expect(run("Foo f = const .new(label: 'Texte');"), hasLength(1));
    });

    test('dot shorthand does not apply the positional Text rule', () {
      expect(run("Text t = .new('Bonjour');"), isEmpty);
    });

    test('marker on a widget closing line exempts its direct literals', () {
      expect(
        run(
          "var a = [\n  Foo(\n    label: 'A',\n    title: 'B',\n  ), // l10n-ignore\n];",
        ),
        isEmpty,
      );
    });

    test('marker closing an enum constant', () {
      expect(
        run(
          "enum E {\n  a(\n    label: 'Texte',\n  ), // l10n-ignore\n  b(label: 'Autre');\n  const E({this.label});\n  final String? label;\n}",
        ),
        hasLength(1),
      );
    });

    test('private widgets', () {
      expect(run("var a = _NavBarItem(label: 'Home');"), hasLength(1));
    });

    test('parenthesized literals', () {
      expect(run("var a = Text(('Bonjour'));"), hasLength(1));
      expect(run("var a = Foo(label: (('Bonjour')));"), hasLength(1));
    });

    test('concatenations with a letter-bearing literal', () {
      expect(run("var a = Text('Bonjour ' + name);"), [
        "<memory>:1:14: hard-coded UI string 'Bonjour '",
      ]);
      expect(run("var a = Text(name + ' !' + other);"), isEmpty);
      expect(run("var a = Text(name + ' fin');"), hasLength(1));
      expect(run("var a = Foo(label: 'a' + 'b');"), hasLength(2));
    });

    test('super, redirecting and enum constructor arguments', () {
      expect(
        run("class A extends B { A() : super(title: 'Bonjour'); }"),
        hasLength(1),
      );
      expect(
        run("class A { A.x() : this(label: 'Bonjour'); A(); }"),
        hasLength(1),
      );
      expect(
        run(
          "enum E { a(label: 'Bonjour'); const E({this.label}); final String? label; }",
        ),
        hasLength(1),
      );
    });

    test('added names and suffixes', () {
      for (final n in [
        'description',
        'placeholder',
        'badge',
        'semanticsLabel',
        'actionText',
        'actionLabel',
        'primaryButtonText',
        'seeAllText',
        'dialogTitle',
      ]) {
        expect(run("var a = Foo($n: 'Texte');"), hasLength(1), reason: n);
      }
    });

    test('marker at the end of a reflowed argument or element', () {
      const src = '''
Widget w() {
  return Column(
    children: [
      Text(
        'Bonjour',
      ), // l10n-ignore
      Text('Autre'),
      Foo(
        label: Text(
          'Salut',
        ), // l10n-ignore
        title: 'Titre',
      ),
    ],
  );
}
''';
      final out = run(src);
      expect(out, hasLength(2));
      expect(out.first, contains(":7:"));
      expect(out.last, contains("'Titre'"));
    });

    test('marker closing the statement', () {
      expect(
        run(
          "void f() {\n  final a = Foo(\n    label: 'Texte',\n  ); // l10n-ignore\n}",
        ),
        isEmpty,
      );
    });

    test('marker on another line does not exempt', () {
      expect(
        run("var a = Text('Un'); var b = 1; // l10n-ignore-not"),
        hasLength(1),
      );
      expect(
        run("var x = 1; // l10n-ignore\nvar a = Text('Un');"),
        hasLength(1),
      );
    });
  });

  group('passes', () {
    test('localized text', () {
      expect(run('var a = Text(context.l10n.title);'), isEmpty);
    });

    test('literals without a letter', () {
      expect(run("var a = Text('42');"), isEmpty);
      expect(run(r"var a = Text('$count');"), isEmpty);
      expect(run(r"var a = Text('${a.b} / ${c}');"), isEmpty);
      expect(run("var a = Text('');"), isEmpty);
      expect(run("var a = Text('€ - 12,5');"), isEmpty);
    });

    test('names outside the set and suffixes', () {
      expect(run("var a = Foo(Text: 'Bonjour');"), isEmpty);
      expect(run("var a = Foo(context: 'Bonjour');"), isEmpty);
      expect(run("var a = Foo(contextual: 'Bonjour');"), isEmpty);
    });

    test('arguments outside the guarded set', () {
      expect(run("var a = Key('k');"), isEmpty);
      expect(run("var a = Text(context.l10n.x, key: Key('k'));"), isEmpty);
      expect(run("var a = Foo(name: 'Bonjour');"), isEmpty);
      expect(run("var a = Foo('Bonjour');"), isEmpty);
    });

    test('only the first positional argument of Text', () {
      expect(run("var a = Text(x, 'Bonjour');"), isEmpty);
    });

    test('methods on an instance are not widgets', () {
      expect(run("var a = foo.text('Bonjour');"), isEmpty);
      expect(run("var a = foo.bar(label: 'Bonjour');"), isEmpty);
      expect(run("var a = foo.bar().baz(label: 'Bonjour');"), isEmpty);
    });

    test('default values: other names and error types are skipped', () {
      expect(run("class P { const P({this.name = 'Bonjour'}); }"), isEmpty);
      expect(run("class P { const P({this.label = ''}); }"), isEmpty);
      expect(run("class P { const P({this.label = kLabel}); }"), isEmpty);
      expect(
        run(
          "class AuthFailure { const AuthFailure({this.message = 'Oops x'}); }",
        ),
        isEmpty,
      );
    });

    test('debug and technical names are never UI text', () {
      expect(run("var a = FocusNode(debugLabel: 'Email field');"), isEmpty);
      expect(
        run("var a = GlobalKey<FormState>(debugLabel: 'loginForm');"),
        isEmpty,
      );
      for (final n in unguardedNames) {
        expect(run("var a = Foo($n: 'Texte long');"), isEmpty, reason: n);
      }
    });

    test('paths, URLs and asset names are not UI text', () {
      expect(
        run(
          "var a = FadeInImage.assetNetwork(placeholder: 'assets/images/loading.gif');",
        ),
        isEmpty,
      );
      expect(run("var a = Foo(label: 'https://example.com/x');"), isEmpty);
      expect(run("var a = Foo(label: 'logo.png');"), isEmpty);
      expect(run("var a = Foo(label: 'a/b');"), isEmpty);
      expect(run("var a = Foo(label: 'Magasins');"), hasLength(1));
      expect(run("var a = Foo(label: 'Enregistrer');"), hasLength(1));
      expect(run("var a = Foo(label: 'Voir logo.png');"), hasLength(1));
    });

    test('defaults outside constructors are not checked', () {
      expect(run("void f({String label = 'Texte'}) {}"), isEmpty);
      expect(run("class A { void m({String title = 'Texte'}) {} }"), isEmpty);
      expect(run("var f = ({String label = 'Texte'}) {};"), isEmpty);
    });

    test('constructor defaults: enum and extension type error types', () {
      expect(
        run(
          "enum E { a; const E({this.label = 'Texte'}); final String label; }",
        ),
        hasLength(1),
      );
      expect(
        run(
          "enum AppError { a; const AppError({this.message = 'Texte long'}); final String message; }",
        ),
        isEmpty,
      );
      expect(
        run(
          "extension type AuthFailure(String s) { AuthFailure.x({String message = 'Texte long'}) : this('a'); }",
        ),
        isEmpty,
      );
      expect(
        run(
          "extension type Box(String s) { Box.x({String label = 'Texte'}) : this('a'); }",
        ),
        hasLength(1),
      );
    });

    test('private functions skip named arguments', () {
      expect(run("var a = _show(title: 'Bonjour');"), isEmpty);
    });

    test('plain functions skip named arguments', () {
      expect(run("var a = showThing(title: 'Bonjour');"), isEmpty);
    });

    test('error and failure types skip named arguments', () {
      expect(
        run("var a = ServerFailure(message: 'Unexpected error');"),
        isEmpty,
      );
      expect(
        run("var a = const AuthException(message: 'Unexpected');"),
        isEmpty,
      );
      expect(run("var a = StateError(message: 'x y');"), isEmpty);
      expect(run("var a = Promotion(title: 'Test');"), hasLength(1));
    });

    test('super call of an error type is skipped', () {
      expect(
        run("class A extends AppException { A() : super(message: 'Oops'); }"),
        isEmpty,
      );
    });

    test('named constructors skip the positional Text rule', () {
      expect(run("var a = Text.rich('Bonjour');"), isEmpty);
    });

    test('a named argument that is not a literal', () {
      expect(run("var a = AppBar(title: Text(context.l10n.t));"), isEmpty);
      expect(run("var a = Foo(label: kLabel);"), isEmpty);
      expect(run("var a = Foo(label: kLabel ?? kOther);"), isEmpty);
    });

    test('Text.rich and other named constructors', () {
      expect(run("var a = Text.rich(TextSpan());"), isEmpty);
    });

    test('marker at the end of the line', () {
      expect(run("var a = Text('Promy'); // l10n-ignore"), isEmpty);
      expect(run("var a = Text('Promy'); // l10n-ignore   "), isEmpty);
    });

    test('marker on the comment line just above', () {
      expect(run("// l10n-ignore\nvar a = Text('Promy');"), isEmpty);
      expect(run("  // l10n-ignore\n  var a = Foo(label: 'x');"), isEmpty);
    });

    test('marker on the last line of a multi-line literal', () {
      expect(run("var a = Text('Un'\n    'Deux'); // l10n-ignore"), isEmpty);
    });

    test('invalid Dart does not throw', () {
      expect(() => run("var a = Text('Un'"), returnsNormally);
    });
  });

  group('configuration', () {
    test('custom sets replace the defaults', () {
      expect(
        checkSource(
          "var a = Foo('x y'); var b = Text('z');",
          constructors: {'Foo'},
          namedArguments: {},
        ),
        hasLength(1),
      );
    });
  });
}
