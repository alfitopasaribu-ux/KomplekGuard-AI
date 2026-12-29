import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/notifications/notification_bell.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('without push, the open dashboard announces only new resident alerts once', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    String account = 'a';
    final items = <String>['old'];
    const banner = 'Ada laporan baru. Periksa status verifikasinya.';
    await http.runWithClient<Future<void>>(
      () async {
        Future<void> tick() async {
          await tester.pump(const Duration(seconds: 40));
          await tester.pumpAndSettle();
        }
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: NotificationBell(
          onAlert: (_) {}, onReports: () {},
        ))));
        await tester.pumpAndSettle();
        expect(find.text(banner), findsNothing);
        items.add('second');
        await tick();
        expect(find.text(banner), findsOneWidget);
        await tick();
        expect(find.text(banner), findsNothing);
        account = 'b';
        items.add('third');
        await tick();
        expect(find.text(banner), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient((request) async {
        expect(request.url.path, '/api/notifications');
        return http.Response(jsonEncode({
          'success': true,
          'data': {
            'userId': account,
            'items': [
              for (final id in items)
                {'id': id, 'type': 'ALERT_NEW', 'isRead': false},
            ],
            'publicKey': 'test',
          },
        }), 200);
      }),
    );
  });
}
