import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/constants/app_constants.dart';
import 'package:frontend/core/theme/nexus_guard_theme.dart';
import 'package:frontend/main.dart';
import 'package:frontend/services/ai_service.dart';
import 'package:frontend/screens/alerts/alert_detail_screen.dart';
import 'package:frontend/screens/alerts/create_alert_screen.dart';
import 'package:frontend/screens/auth/login_screen.dart';
import 'package:frontend/screens/auth/register_screen.dart';
import 'package:frontend/screens/dashboard/dashboard_screen.dart';
import 'package:frontend/widgets/neighborhood_logo.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _captureUi = bool.fromEnvironment('CAPTURE_UI');
const _captureDirectory = String.fromEnvironment(
  'UI_CAPTURE_DIR',
  defaultValue: 'C:/komplekguard-ai/.cache/flutter-v3',
);
const _user = <String, dynamic>{
  'id': 'test-warga',
  'name': 'Nadia Warga',
  'email': 'nadia@example.test',
  'role': 'WARGA',
};
const _token = 'test-session-token';
final _captureBoundary = GlobalKey();

Map<String, Object> _session() => {
      AppConstants.tokenKey: _token,
      AppConstants.userKey: jsonEncode(_user),
    };

Map<String, dynamic> _alert({String title = 'Pohon tumbang di gerbang'}) => {
      'id': 'test-alert',
      'title': title,
      'description': 'Dahan menutup sebagian akses masuk lingkungan.',
      'status': 'DIPROSES',
      'latitude': -8.65,
      'longitude': 115.2167,
      'createdAt': '2026-01-02T03:04:00.000Z',
      'user': {'id': 'reporter', 'name': 'Budi Pelapor'},
      'category': {'name': 'Pohon Tumbang', 'type': 'BENCANA'},
      'responses': [
        {'id': 'response-1', 'responseStatus': 'MENUJU_LOKASI'},
        {'id': 'response-2', 'responseStatus': 'MEMBANTU'},
      ],
      'riskLevel': 'SEDANG',
      'aiSummaries': [
        {'riskLevel': 'TINGGI', 'summary': 'Hindari area pohon tumbang.'},
      ],
    };

http.Response _json(Map<String, dynamic> body, {int status = 200}) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json; charset=utf-8'});

http.Response _alerts([List<dynamic> alerts = const []]) =>
    _json({'success': true, 'data': alerts});

http.Response _authSuccess() => _json({
      'success': true,
      'data': {'token': _token, 'user': _user},
    });

Future<void> _frames(WidgetTester tester) async {
  // Storage/HTTP futures may start route transitions after the first frame.
  // Advance several bounded frames so outgoing routes finish their animation;
  // a single large jump can occur before that transition has even started.
  // Avoid pumpAndSettle because loading indicators and dashboard polls persist.
  await tester.pump();
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _withApi(
  WidgetTester tester,
  Future<void> Function(List<http.Request> requests) body, {
  FutureOr<http.Response> Function(http.Request request)? respond,
}) async {
  final requests = <http.Request>[];
  await http.runWithClient<Future<void>>(
    () async {
      try {
        await body(requests);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
    // The top-level HTTP helpers close their client after every request.
    () => MockClient((request) async {
      requests.add(request);
      if (respond != null) return await respond(request);
      if (request.method == 'GET' && request.url.path == '/api/alerts/active') {
        return _alerts();
      }
      throw StateError(
          'Unexpected HTTP request: ${request.method} ${request.url}');
    }),
  );
}

void _viewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _screen(
  WidgetTester tester,
  Widget screen, {
  double textScale = 1,
}) async {
  await tester.pumpWidget(RepaintBoundary(
    key: _captureBoundary,
    child: MaterialApp(
      key: UniqueKey(),
      debugShowCheckedModeBanner: false,
      theme: NexusGuard.theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: screen,
    ),
  ));
  await _frames(tester);
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.tap(target);
  await _frames(tester);
}

Future<void> _loginFields(WidgetTester tester) async {
  await tester.enterText(
      find.byKey(const ValueKey('login_email')), ' nadia@example.test ');
  await tester.enterText(
      find.byKey(const ValueKey('login_password')), 'password-test');
}

Future<void> _registerFields(WidgetTester tester) async {
  await tester.enterText(
      find.byKey(const ValueKey('register_name')), ' Nadia Warga ');
  await tester.enterText(
      find.byKey(const ValueKey('register_email')), ' nadia@example.test ');
  await tester.enterText(
      find.byKey(const ValueKey('register_phone')), ' 081234000000 ');
  await tester.enterText(
      find.byKey(const ValueKey('register_password')), 'password-test');
}

bool _fieldHasError(WidgetTester tester, String key) =>
    tester.state<FormFieldState<String>>(find.byKey(ValueKey(key))).hasError;

ButtonStyleButton _button(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(find
        .descendant(
          of: find.byKey(ValueKey(key)),
          matching:
              find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
          matchRoot: true,
        )
        .first);

void _expectNeighborhoodLogo(WidgetTester tester, double size) {
  final logo = find.byType(NeighborhoodLogo);
  expect(logo, findsOneWidget);
  expect(tester.getSize(logo), Size.square(size));
  final photo = tester.widget<Image>(
    find.descendant(of: logo, matching: find.byType(Image)),
  );
  expect(photo.image, const AssetImage('assets/images/neighborhood.webp'));
  expect(photo.fit, BoxFit.cover);
}

Future<void> _expectSession() async {
  final prefs = await SharedPreferences.getInstance();
  expect(prefs.getString(AppConstants.tokenKey), _token);
  expect(jsonDecode(prefs.getString(AppConstants.userKey)!), _user);
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!_captureUi) return;
  final scrollables = find.byType(Scrollable);
  if (scrollables.evaluate().isNotEmpty) {
    final position = tester.state<ScrollableState>(scrollables.first).position;
    position.jumpTo(position.minScrollExtent);
  }
  await _frames(tester);
  await tester.runAsync(() async {
    final boundary = _captureBoundary.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final output = File('$_captureDirectory/$name.png');
    await output.parent.create(recursive: true);
    await output.writeAsBytes(data!.buffer.asUint8List(), flush: true);
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  setUpAll(() async {
    if (!_captureUi) return;
    // Real glyphs for optional local screenshots, independent of production.
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? 'D:/SDK/flutter';
    // Ahem is the widget-test fallback for explicit styles without a family.
    // Alias it to real glyphs only for screenshots, leaving ordinary tests and
    // all production typography unchanged.
    for (final family in ['Roboto', 'Ahem']) {
      final loader = FontLoader(family);
      for (final font in [
        'Roboto-Regular.ttf',
        'Roboto-Medium.ttf',
        'Roboto-Bold.ttf'
      ]) {
        loader.addFont(() async {
          final bytes =
              await File('$sdk/bin/cache/artifacts/material_fonts/$font')
                  .readAsBytes();
          return ByteData.sublistView(bytes);
        }());
      }
      await loader.load();
    }
    final icons = FontLoader('MaterialIcons');
    icons.addFont(() async {
      final bytes = await File(
              '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
          .readAsBytes();
      return ByteData.sublistView(bytes);
    }());
    await icons.load();
  });

  testWidgets('startup without a session reaches login without an API request',
      (tester) async {
    _viewport(tester, const Size(390, 844));
    await _withApi(tester, (requests) async {
      await tester.pumpWidget(const KomplekGuardApp());
      _expectNeighborhoodLogo(tester, 80);
      await tester.pump(const Duration(seconds: 2));
      await _frames(tester);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      expect(requests, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('startup restores saved user and sends the saved Bearer token',
      (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    _viewport(tester, const Size(390, 844));
    await _withApi(tester, (requests) async {
      await tester.pumpWidget(const KomplekGuardApp());
      _expectNeighborhoodLogo(tester, 80);
      await tester.pump(const Duration(seconds: 2));
      await _frames(tester);
      expect(find.byType(DashboardScreen), findsOneWidget);
      _expectNeighborhoodLogo(tester, 38);
      expect(find.textContaining('Nadia'), findsWidgets);
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.toString(), '${AppConstants.baseUrl}/alerts/active');
      expect(request.headers['authorization'], 'Bearer $_token');
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('login validates required fields and email before sending HTTP',
      (tester) async {
    _viewport(tester, const Size(390, 844));
    await _withApi(tester, (requests) async {
      await _screen(tester, const LoginScreen());
      await _tap(tester, 'login_submit');
      expect(_fieldHasError(tester, 'login_email'), isTrue);
      expect(_fieldHasError(tester, 'login_password'), isTrue);
      await tester.enterText(
          find.byKey(const ValueKey('login_email')), 'bukan-email');
      await tester.enterText(
          find.byKey(const ValueKey('login_password')), 'password-test');
      await _tap(tester, 'login_submit');
      expect(_fieldHasError(tester, 'login_email'), isTrue);
      expect(requests, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppConstants.tokenKey), isNull);
    });
  });

  testWidgets('registration validates name email and password locally',
      (tester) async {
    _viewport(tester, const Size(390, 844));
    await _withApi(tester, (requests) async {
      await _screen(tester, const RegisterScreen());
      await _tap(tester, 'register_submit');
      for (final key in [
        'register_name',
        'register_email',
        'register_password'
      ]) {
        expect(_fieldHasError(tester, key), isTrue, reason: key);
      }
      expect(_fieldHasError(tester, 'register_phone'), isFalse);
      expect(requests, isEmpty);
    });
  });

  for (final registration in [false, true]) {
    testWidgets(
        '${registration ? 'registration' : 'login'} displays backend rejection without starting a session',
        (tester) async {
      final prefix = registration ? 'register' : 'login';
      final message =
          registration ? 'Email sudah terdaftar' : 'Email atau password salah';
      _viewport(tester, const Size(390, 844));
      await _withApi(tester, (requests) async {
        await _screen(tester,
            registration ? const RegisterScreen() : const LoginScreen());
        if (registration) {
          await _registerFields(tester);
        } else {
          await _loginFields(tester);
        }
        await _tap(tester, '${prefix}_submit');
        expect(find.byKey(ValueKey('${prefix}_error')), findsOneWidget);
        expect(find.text(message), findsOneWidget);
        expect(find.byType(DashboardScreen), findsNothing);
        expect(requests, hasLength(1));
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(AppConstants.tokenKey), isNull);
        expect(prefs.getString(AppConstants.userKey), isNull);
        expect(_button(tester, '${prefix}_submit').onPressed, isNotNull);
      },
          respond: (_) =>
              _json({'success': false, 'message': message}, status: 401));
    });
  }

  testWidgets('login disables input and duplicate submissions while pending',
      (tester) async {
    final pending = Completer<http.Response>();
    _viewport(tester, const Size(390, 844));
    await _withApi(tester, (requests) async {
      await _screen(tester, const LoginScreen());
      await _loginFields(tester);
      await _tap(tester, 'login_submit');
      expect(requests, hasLength(1));
      expect(_button(tester, 'login_submit').onPressed, isNull);
      expect(
          tester
              .widget<TextFormField>(find.byKey(const ValueKey('login_email')))
              .enabled,
          isFalse);
      expect(
          tester
              .widget<TextFormField>(
                  find.byKey(const ValueKey('login_password')))
              .enabled,
          isFalse);
      pending
          .complete(_json({'success': false, 'message': 'Silakan coba lagi'}));
      await _frames(tester);
      expect(_button(tester, 'login_submit').onPressed, isNotNull);
      expect(find.text('Silakan coba lagi'), findsOneWidget);
    }, respond: (_) => pending.future);
  });

  for (final registration in [false, true]) {
    testWidgets(
        '${registration ? 'registration' : 'login'} preserves API payload session and dashboard navigation',
        (tester) async {
      final prefix = registration ? 'register' : 'login';
      _viewport(tester, const Size(390, 844));
      await _withApi(tester, (requests) async {
        await _screen(tester,
            registration ? const RegisterScreen() : const LoginScreen());
        if (registration) {
          await _registerFields(tester);
        } else {
          await _loginFields(tester);
        }
        await _tap(tester, '${prefix}_submit');
        final authRequest = requests.first;
        expect(authRequest.method, 'POST');
        expect(
            authRequest.url.toString(), '${AppConstants.baseUrl}/auth/$prefix');
        expect(
            authRequest.headers['content-type'], contains('application/json'));
        expect(jsonDecode(authRequest.body), {
          if (registration) 'name': 'Nadia Warga',
          'email': 'nadia@example.test',
          'password': 'password-test',
          if (registration) 'phone': '081234000000',
        });
        await _expectSession();
        expect(find.byType(DashboardScreen), findsOneWidget);
        expect(find.byType(LoginScreen), findsNothing);
        expect(find.byType(RegisterScreen), findsNothing);
        expect(requests.last.url.path, '/api/alerts/active');
        expect(requests.last.headers['authorization'], 'Bearer $_token');
        expect(tester.takeException(), isNull);
      },
          respond: (request) => request.url.path.startsWith('/api/auth/')
              ? _authSuccess()
              : _alerts());
    });
  }

  testWidgets(
      'registration link opens the form and returns to the original login',
      (tester) async {
    _viewport(tester, const Size(390, 844));
    await _withApi(tester, (requests) async {
      await _screen(tester, const LoginScreen());
      await _tap(tester, 'login_register');
      expect(find.byType(RegisterScreen), findsOneWidget);
      await _tap(tester, 'register_login');
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(RegisterScreen), findsNothing);
      expect(requests, isEmpty);
    });
  });

  testWidgets('dashboard distinguishes loading from a confirmed empty list',
      (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    final pending = Completer<http.Response>();
    _viewport(tester, const Size(390, 844));
    await _withApi(tester, (requests) async {
      await _screen(tester, const DashboardScreen());
      _expectNeighborhoodLogo(tester, 38);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('dashboard-welcome')),
          matching:
              find.image(const AssetImage('assets/images/neighborhood.webp')),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('dashboard-loading')), findsOneWidget);
      expect(find.byKey(const ValueKey('dashboard-empty')), findsNothing);
      pending.complete(_alerts());
      await _frames(tester);
      expect(find.byKey(const ValueKey('dashboard-loading')), findsNothing);
      expect(find.byKey(const ValueKey('dashboard-empty')), findsOneWidget);
      expect(requests, hasLength(1));
    }, respond: (_) => pending.future);
  });

  testWidgets('drafting preserves the resident title and displays the proposal', (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    _viewport(tester, const Size(390, 844));
    final draft = Completer<http.Response>();
    await _withApi(tester, (_) async {
      const geo = MethodChannel('flutter.baseflow.com/geolocator');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(geo, (call) async => 0);
      addTearDown(() => messenger.setMockMethodCallHandler(geo, null));
      await _screen(tester, const CreateAlertScreen());
      await tester.enterText(find.byKey(const Key('create_title')), 'Pembakaran sampah');
      await tester.enterText(find.byKey(const Key('create_description')), 'api kecil');
      await _tap(tester, 'create_ai_draft');
      expect(find.text('Merapikan deskripsi...'), findsOneWidget);
      draft.complete(_json({'success': true, 'data': {
        'title': 'Api kecil', 'description': 'Api kecil.',
      }}));
      await _frames(tester);
      expect(find.text('Pembakaran sampah'), findsOneWidget);
      expect(find.text('Api kecil.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, respond: (r) async => r.url.path.endsWith('/voice-alert-draft')
        ? await draft.future : _json({'success': true, 'data': []}));
  });

  testWidgets('new incident shares only choices made at confirmation', (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    _viewport(tester, const Size(390, 844));
    await _withApi(tester, (requests) async {
      const geo = MethodChannel('flutter.baseflow.com/geolocator');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(geo, (call) async => 0);
      addTearDown(() => messenger.setMockMethodCallHandler(geo, null));
      await _screen(tester, const CreateAlertScreen());
      await _tap(tester, 'create_category');
      await tester.tap(find.text('Pohon tumbang').last);
      await _frames(tester);
      await tester.enterText(find.byKey(const Key('create_title')), 'Pohon tumbang');
      await tester.enterText(find.byKey(const Key('create_description')), 'Contoh pengujian lokal');
      await _tap(tester, 'create_next');
      await tester.enterText(find.byKey(const Key('create_latitude')), '-8.650123');
      await tester.enterText(find.byKey(const Key('create_longitude')), '115.21678');
      await _frames(tester);
      expect(find.text('Jalan / wilayah'), findsOneWidget);
      expect(find.text('Patokan'), findsOneWidget);
      expect(find.textContaining('(opsional)'), findsNothing);
      expect(find.textContaining('bisa meleset'), findsNothing);
      await _tap(tester, 'create_check_street');
      expect(find.text('Jalan Peta'), findsOneWidget);
      expect(find.textContaining('Koreksi jika'), findsNothing);
      await tester.enterText(find.byKey(const Key('create_latitude')), '-8.650124');
      await _frames(tester);
      expect(find.text('Jalan Peta'), findsNothing);
      await tester.enterText(find.byKey(const Key('create_street')), 'Jalan Koreksi');
      await tester.enterText(find.byKey(const Key('create_landmark')), 'Lantai 2');
      await _frames(tester);
      await _tap(tester, 'create_location_confirm');
      await _tap(tester, 'create_next');
      expect(find.text('Berbagi dengan warga'), findsOneWidget);
      await _tap(tester, 'share-location');
      await _tap(tester, 'share-profile');
      await _tap(tester, 'create_submit');
      final preview = requests.singleWhere((r) => r.url.path.endsWith('/alerts/location-preview'));
      expect(jsonDecode(preview.body), {'latitude': -8.650123, 'longitude': 115.21678});
      final payload = jsonDecode(requests.singleWhere(
          (r) => r.method == 'POST' && r.url.path.endsWith('/alerts')).body);
      expect(payload['shareLocation'], true);
      expect(payload['shareProfile'], true);
      expect(payload['shareEvidence'], isNull);
      expect(payload['latitude'], -8.650124);
      expect(payload['longitude'], 115.21678);
      expect(payload['locationSource'], 'manual');
      expect(payload['locationAccuracyMeters'], isNull);
      expect(payload['address'], 'Jalan Koreksi');
      expect(payload['landmark'], 'Lantai 2');
      expect(tester.takeException(), isNull);
    }, respond: (request) {
      if (request.url.path.endsWith('/alerts/location-preview')) {
        return _json({'success': true, 'data': {'address': 'Jalan Peta', 'hasStreet': true}});
      }
      if (request.url.path.endsWith('/categories')) {
        return _json({'success': true, 'data': [{'id': 'tree', 'name': 'Pohon tumbang'}]});
      }
      return _json({'success': false, 'message': 'Local test'});
    });
  });

  for (final size in [const Size(390, 844), const Size(980, 1720), const Size(568, 320)]) {
    testWidgets('incident covers the screen through loading, retry and success at $size', (tester) async {
      SharedPreferences.setMockInitialValues(_session());
      _viewport(tester, size);
      final first = Completer<http.Response>();
      var calls = 0;
      await _withApi(tester, (_) async {
        await _screen(tester, const AlertDetailScreen(alertId: 'test-alert'),
            textScale: size.height < 400 ? 1.4 : 1);
        void checkSurface() {
          final surface = tester.getRect(find.byKey(const ValueKey('detail-surface')));
          expect(surface.bottom, size.height);
          expect(surface.width, size.width);
          expect(tester.takeException(), isNull);
        }
        checkSurface();
        expect(find.byKey(const ValueKey('detail-loading')), findsOneWidget);
        expect(find.text('Memuat detail laporan'), findsOneWidget);
        expect(find.byKey(const ValueKey('detail-location')), findsNothing);
        first.complete(_json({'success': false, 'message': 'Coba kembali'}, status: 503));
        await _frames(tester);
        checkSurface();
        expect(find.byKey(const ValueKey('detail-loading')), findsNothing);
        expect(find.byKey(const ValueKey('detail-retry')), findsOneWidget);
        await _tap(tester, 'detail-retry');
        checkSurface();
        expect(find.byKey(const ValueKey('detail-location')), findsOneWidget);
        expect(find.text('Catatan'), findsOneWidget);
        expect(find.textContaining('(opsional)'), findsNothing);
      }, respond: (_) async => ++calls == 1 ? await first.future : _json({
        'success': true,
        'data': {..._alert(), 'userId': 'other', 'user': {'id': 'other', 'name': 'Warga'}},
      }));
    });
  }

  testWidgets('source file only accompanies an explicit photo review', (tester) async {
    await _withApi(tester, (requests) async {
      await AiService.fullAnalysis(alertId: 'a', credentialPhoto: 'private');
      await AiService.fullAnalysis(alertId: 'a', analyzePhoto: true, credentialPhoto: 'signed');
      expect(jsonDecode(requests.first.body), {'alertId': 'a'});
      expect(jsonDecode(requests.last.body), {
        'alertId': 'a', 'analyzePhoto': true, 'credentialPhoto': 'signed',
      });
    }, respond: (_) => _json({'success': true}));
  });

  testWidgets('report advice is text only and separates evidence from urgency', (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    _viewport(tester, const Size(342, 760));
    await _withApi(tester, (_) async {
      await _screen(tester, const AlertDetailScreen(alertId: 'test-alert'), textScale: 1.15);
      for (final title in ['Analisis AI', 'Saran Tindakan', 'Pemeriksaan Foto',
          'Alasan penilaian risiko', 'Urgensi penanganan: Darurat', 'Risiko: Tinggi']) {
        expect(find.text(title, findRichText: true), findsOneWidget);
      }
      expect(find.textContaining('tanda visual'), findsOneWidget);
      expect(find.textContaining('tampak berbeda'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('detail-ai-advice')),
          matching: find.text('Pemeriksaan Foto')), findsOneWidget);
      for (final icon in [Icons.smart_toy_outlined, Icons.verified_user_outlined,
          Icons.camera_alt_outlined, Icons.shield_outlined]) {
        expect(find.byIcon(icon), findsNothing);
      }
      expect(tester.takeException(), isNull);
    }, respond: (_) => _json({'success': true, 'data': {
      ..._alert(),
      'photoUrl': 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      'aiSummaries': [{
        'riskLevel': 'TINGGI', 'urgency': 'DARURAT',
        'summary': 'Pohon menghalangi jalan.',
        'riskReason': 'Dahan dapat menimpa pengguna jalan.',
        'recommendedAction': 'Hindari lokasi dan hubungi petugas.',
        'photoReview': {'origin': 'INDIKASI', 'match': 'BERBEDA'},
      }],
    }}));
  });

  testWidgets('limited text evidence is provisional without implying a photo', (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    _viewport(tester, const Size(320, 720));
    await _withApi(tester, (_) async {
      await _screen(tester, const AlertDetailScreen(alertId: 'test-alert'), textScale: 1.2);
      expect(find.text('Risiko sementara: Sedang'), findsOneWidget);
      expect(find.text('Urgensi penanganan: Perlu segera diperiksa'), findsOneWidget);
      expect(find.textContaining('Skala api'), findsOneWidget);
      expect(find.text('Pemeriksaan Foto'), findsNothing);
      expect(tester.takeException(), isNull);
    }, respond: (_) => _json({'success': true, 'data': {
      ..._alert(title: 'Pembakaran sampah'),
      'photoUrl': null,
      'aiSummaries': [{
        'riskLevel': 'SEDANG', 'urgency': 'SEGERA', 'provisional': true,
        'summary': 'Pelapor melihat orang membakar sampah.',
        'riskReason': 'Skala api belum diketahui.',
        'recommendedAction': 'Jaga jarak dan beri tahu petugas.',
      }],
    }}));
  });

  testWidgets('different photo shows temporary risk and the reason on narrow screens', (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    _viewport(tester, const Size(320, 720));
    await _withApi(tester, (_) async {
      await _screen(tester, const AlertDetailScreen(alertId: 'test-alert'), textScale: 1.2);
      expect(find.text('Risiko sementara: Tinggi'), findsOneWidget);
      expect(find.text('Urgensi penanganan: Perlu segera diperiksa'), findsOneWidget);
      expect(find.textContaining('dapur', findRichText: true), findsOneWidget);
      expect(find.textContaining('Api dapat menyebar'), findsOneWidget);
      expect(find.textContaining('hanya menggunakan teks'), findsNothing);
      expect(find.textContaining('tampak berbeda'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'photo-mismatch');
    }, respond: (_) => _json({'success': true, 'data': {
      ..._alert(title: 'Laporan pencurian'),
      'category': {'name': 'Pencurian'},
      'description': 'Pelapor menyebut pencurian tanpa korban luka.',
      'photoUrl': 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      'aiSummaries': [{
        'riskLevel': 'TINGGI', 'urgency': 'SEGERA',
        'summary': 'Pelapor menyebut pencurian. Foto memperlihatkan nyala api dan asap tebal di dapur.',
        'riskReason': 'Api dapat menyebar.',
        'recommendedAction': 'Hubungi petugas dari tempat aman.',
        'photoReview': {'origin': 'RAGU', 'match': 'BERBEDA', 'provisional': true},
      }],
    }}));
  });

  testWidgets('incident warns before approach and helpers opt in per response', (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    _viewport(tester, const Size(360, 780));
    await _withApi(tester, (requests) async {
      await _screen(tester, const AlertDetailScreen(alertId: 'test-alert'));
      expect(find.textContaining('Jangan mendekati lokasi.'), findsWidgets);
      expect(find.text('kontak@example.test'), findsOneWidget);
      await _tap(tester, 'share-responder-profile');
      await _tap(tester, 'detail-response-SAYA_BISA_BANTU');
      final sent = requests.where((r) => r.method == 'POST');
      expect(jsonDecode(sent.single.body)['shareProfile'], true);
      await _tap(tester, 'detail-response-SUDAH_DI_LOKASI');
      expect(jsonDecode(sent.last.body)['shareProfile'], isNull);
      expect(tester.takeException(), isNull);
    }, respond: (request) => _json({'success': true, 'data': {
      ..._alert(), 'verificationStatus': 'BELUM_DIVERIFIKASI',
      'user': {'id': 'reporter', 'name': 'Budi', 'email': 'kontak@example.test'},
    }}));
  });

  testWidgets('detail poll keeps actions active and rechecks the owner',
      (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    _viewport(tester, const Size(390, 844));
    final pending = Completer<http.Response>();
    var reads = 0;
    await _withApi(tester, (requests) async {
      await _screen(tester, const AlertDetailScreen(alertId: 'test-alert'));
      expect(_button(tester, 'detail-delete-alert').onPressed, isNotNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pump();
      expect(reads, 2);
      expect(_button(tester, 'detail-update-status').onPressed, isNotNull);
      expect(_button(tester, 'detail-delete-alert').onPressed, isNotNull);
      expect(
          tester.widget<TextField>(
              find.byKey(const ValueKey('detail-response-note'))).enabled,
          isTrue);

      await _tap(tester, 'detail-delete-alert');
      await _tap(tester, 'detail-confirm-delete');
      expect(requests, hasLength(2));
      // The pending read now reports a different owner. No DELETE is allowed.
      pending.complete(_json({'success': true, 'data': _alert()}));
      await _frames(tester);
      expect(find.byKey(const ValueKey('detail-owner-actions')), findsNothing);
      expect(requests.map((request) => request.method), ['GET', 'GET']);
      expect(tester.takeException(), isNull);
    }, respond: (request) {
      if (++reads == 1) {
        return _json({
          'success': true,
          'data': {..._alert(), 'user': _user},
        });
      }
      return pending.future;
    });
  });

  testWidgets('dashboard error offers retry instead of declaring an empty area',
      (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    var attempts = 0;
    _viewport(tester, const Size(390, 844));
    await _withApi(tester, (requests) async {
      await _screen(tester, const DashboardScreen());
      expect(find.byKey(const ValueKey('dashboard-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('dashboard-empty')), findsNothing);
      await _tap(tester, 'dashboard-retry');
      expect(find.byKey(const ValueKey('dashboard-error')), findsNothing);
      expect(find.byKey(const ValueKey('dashboard-empty')), findsOneWidget);
      expect(requests, hasLength(2));
      expect(tester.takeException(), isNull);
    }, respond: (_) {
      attempts++;
      return attempts == 1
          ? _json({'success': false, 'message': 'Koneksi laporan terputus'},
              status: 503)
          : _alerts();
    });
  });

  testWidgets(
      'dashboard renders server incidents and refreshes through its poll',
      (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    var attempts = 0;
    _viewport(tester, const Size(1440, 1000));
    await _withApi(tester, (requests) async {
      await _screen(tester, const DashboardScreen());
      expect(find.textContaining('Nadia'), findsWidgets);
      expect(find.text('Pohon tumbang di gerbang'), findsWidgets);
      expect(find.textContaining('Budi Pelapor'), findsWidgets);
      expect(find.text('Tinggi'), findsWidgets);
      expect(
          tester
              .widget<Text>(
                  find.byKey(const ValueKey('dashboard-active-count')))
              .data,
          '1');
      expect(
          tester
              .widget<Text>(
                  find.byKey(const ValueKey('dashboard-waiting-count')))
              .data,
          '0');
      expect(
          tester
              .widget<Text>(
                  find.byKey(const ValueKey('dashboard-response-count')))
              .data,
          '2');
      expect(find.byKey(const ValueKey('dashboard-empty')), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await _frames(tester);
      expect(requests, hasLength(2));
      expect(find.text('Laporan sudah diperbarui'), findsWidgets);
      expect(find.text('Pohon tumbang di gerbang'), findsNothing);
      expect(tester.takeException(), isNull);
    }, respond: (_) {
      attempts++;
      return _alerts([
        _alert(
            title: attempts == 1
                ? 'Pohon tumbang di gerbang'
                : 'Laporan sudah diperbarui')
      ]);
    });
  });

  testWidgets(
      'dashboard preserves feature navigation and logout clears session',
      (tester) async {
    SharedPreferences.setMockInitialValues(_session());
    _viewport(tester, const Size(1440, 1000));
    await _withApi(tester, (requests) async {
      await _screen(tester, const DashboardScreen());
      for (final key in [
        'dashboard-create-alert',
        'dashboard-open-map',
        'dashboard-open-assistant',
        'dashboard-open-contacts',
        'dashboard-all-alerts',
        'dashboard-nav-profile',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      await _tap(tester, 'dashboard-account-menu');
      await tester.tap(find.text('Keluar'));
      await _frames(tester);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppConstants.tokenKey), isNull);
      expect(prefs.getString(AppConstants.userKey), isNull);
      expect(tester.takeException(), isNull);
    });
  });

  final viewports = <({String name, Size size, double scale})>[
    (name: 'small-mobile', size: const Size(320, 740), scale: 1),
    (name: 'mobile', size: const Size(390, 844), scale: 1),
    (name: 'desktop', size: const Size(1440, 1000), scale: 1),
    (name: 'large-text', size: const Size(390, 844), scale: 1.4),
  ];
  for (final viewport in viewports) {
    testWidgets('auth and dashboard remain usable on ${viewport.name}',
        (tester) async {
      _viewport(tester, viewport.size);
      await _withApi(tester, (requests) async {
        await _screen(tester, const LoginScreen(), textScale: viewport.scale);
        _expectNeighborhoodLogo(tester, 45);
        await tester.ensureVisible(find.byKey(const ValueKey('login_submit')));
        expect(find.byKey(const ValueKey('login_email')), findsOneWidget);
        expect(_button(tester, 'login_submit').onPressed, isNotNull);
        expect(tester.takeException(), isNull);
        await _capture(tester, 'login-${viewport.name}');

        await _screen(tester, const RegisterScreen(),
            textScale: viewport.scale);
        _expectNeighborhoodLogo(tester, 45);
        await tester
            .ensureVisible(find.byKey(const ValueKey('register_submit')));
        expect(find.byKey(const ValueKey('register_phone')), findsOneWidget);
        expect(_button(tester, 'register_submit').onPressed, isNotNull);
        expect(tester.takeException(), isNull);
        await _capture(tester, 'register-${viewport.name}');

        SharedPreferences.setMockInitialValues(_session());
        await _screen(tester, const DashboardScreen(),
            textScale: viewport.scale);
        _expectNeighborhoodLogo(tester, 38);
        expect(find.byType(DashboardScreen), findsOneWidget);
        expect(find.text('Pohon tumbang di gerbang'), findsWidgets);
        expect(find.byKey(const ValueKey('dashboard-error')), findsNothing);
        expect(tester.takeException(), isNull);
        await _capture(tester, 'dashboard-${viewport.name}');
      }, respond: (_) => _alerts([_alert()]));
    });
  }
}
