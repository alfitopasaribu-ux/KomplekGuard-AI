// ignore_for_file: curly_braces_in_flow_control_structures, prefer_interpolation_to_compose_strings

import 'dart:async';
import 'package:flutter/material.dart';
import 'inbox.dart';

class NotificationBell extends StatefulWidget {
  final ValueChanged<String> onAlert;
  final VoidCallback onReports;
  const NotificationBell({super.key, required this.onAlert, required this.onReports});

  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell> {
  final _revision = ValueNotifier(0);
  List<Map<String, dynamic>> _items = [];
  Timer? _timer;
  bool _hasSnapshot = false;
  String _key = '', _user = '', _info = '';
  String _endpoint = '';
  DateTime? _confirmed;
  bool _active = false, _busy = false, _loading = false;

  @override
  void initState() {
    super.initState();
    _refresh(initial: true);
    _timer = Timer.periodic(const Duration(seconds: 40), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _refresh();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    // The modal can remain mounted for its closing animation.
    _revision.dispose();
    super.dispose();
  }

  void _redraw() {
    if (!mounted) return;
    _revision.value++;
    setState(() {});
  }

  Future<void> _bind(Map<String, dynamic> state, {bool force = false}) async {
    final sub = state['subscription'];
    if (sub is! Map || sub['endpoint'] is! String || _key.isEmpty) {
      _active = false;
      _endpoint = '';
      _confirmed = null;
      if (state['error'] != null || force || _key.isEmpty || _info.startsWith('Notifikasi aktif')) {
        _info = state['error'] ?? 'Notifikasi perangkat belum aktif.';
      }
      return;
    }
    if (!force && _active && _endpoint == sub['endpoint'] && _confirmed != null &&
        DateTime.now().difference(_confirmed!) < const Duration(minutes: 5)) return;
    _active = false;
    try {
      final result = await inbox({'op': 'bind', 'expectedUserId': _user, 'subscription': sub});
      if (result['active'] != true) throw StateError('bind');
      _endpoint = sub['endpoint'] as String;
      _confirmed = DateTime.now();
      _active = true;
      _info = 'Notifikasi aktif di perangkat ini. Gunakan tombol uji untuk memeriksa penerimaan.';
    } catch (_) {
      // Keep a valid local subscription. The next refresh can bind it again.
      _info = 'Izin diberikan, tetapi server belum mengonfirmasi pendaftaran. Muat ulang lonceng untuk mencoba lagi.';
    }
  }

  Future<void> _refresh({bool initial = false, bool force = false}) async {
    if (_loading || _busy) return;
    _loading = true;
    if (!initial) _redraw();
    String? target;
    try {
      final data = await inbox();
      if (!mounted) return;
      final previous = _items.map((item) => item['id']).toSet();
      final sameAccount = _hasSnapshot && _user == data['userId'];
      _items = List<Map<String, dynamic>>.from(data['items'] as List);
      _hasSnapshot = true;
      _key = data['publicKey'] ?? '';
      if (_user != data['userId']) {
        _active = false;
        _endpoint = '';
        _info = '';
      }
      _user = data['userId'];
      if (initial) target = (await devicePush('take'))['id'];
      final state = await devicePush('status', _key, _user);
      if (!mounted) return;
      await _bind(state, force: force);
      if (mounted && sameAccount && !_active && ModalRoute.of(context)?.isCurrent == true) {
        // A failed Web Push registration must not silence the open dashboard.
        final fresh = _items.where((n) => n['type'] == 'ALERT_NEW' &&
            n['isRead'] == false && !previous.contains(n['id'])).toList();
        if (fresh.isNotEmpty) {
          final account = _user;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
            persist: false,
            duration: const Duration(seconds: 7),
            content: Text(fresh.length == 1
                ? 'Ada laporan baru. Periksa status verifikasinya.'
                : 'Ada ${fresh.length} laporan baru. Periksa status verifikasinya.'),
            action: SnackBarAction(label: 'Lihat', onPressed: () {
              if (mounted && _user == account) _show();
            }),
          ));
        }
      }
    } catch (_) {
      _active = false;
      _info = 'Notifikasi belum dapat dimuat. Silakan coba lagi.';
    } finally {
      _loading = false;
      _redraw();
    }
    if (mounted && target != null) await _read(target);
  }

  Future<void> _toggle() async {
    if (_busy || _loading) return;
    _busy = true;
    _redraw();
    try {
      if (_active) {
        _active = false;
        await disconnectPush();
        _endpoint = '';
        _info = 'Notifikasi perangkat dimatikan.';
      } else {
        final state = await devicePush('enable', _key, _user);
        if (!mounted) return;
        await _bind(state, force: true);
      }
    } catch (_) {
      _info = 'Perubahan belum terkonfirmasi. Muat ulang lonceng.';
    } finally {
      _busy = false;
      _redraw();
    }
  }

  Future<void> _testDevice() async {
    if (_busy || _loading || !_active) return;
    _busy = true;
    _redraw();
    try {
      final data = await inbox({'op': 'test', 'expectedUserId': _user, 'endpoint': _endpoint});
      if (data['scheduled'] != true) throw StateError('test');
      _info = 'Uji dijadwalkan sekitar 8 detik lagi. Tutup tab sekarang tanpa keluar dari akun, lalu periksa notifikasi HP.';
    } catch (_) {
      _info = 'Uji belum dijadwalkan. Muat ulang lonceng dan coba lagi setelah 30 detik.';
    } finally {
      _busy = false;
      _redraw();
    }
  }

  Future<void> _read(String id) async {
    try {
      final data = await inbox({'op': 'read', 'id': id});
      if (!mounted) return;
      for (final n in _items) {
        if (n['id'] == id) n['isRead'] = true;
      }
      _redraw();
      final alert = data['alertId'];
      if (alert is String && alert.isNotEmpty) widget.onAlert(alert);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Notifikasi tidak dapat dibuka dengan akun ini.')));
      }
    }
  }

  Future<void> _show() async {
    _refresh();
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xff102e28),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .79,
        child: SafeArea(child: ValueListenableBuilder<int>(
          valueListenable: _revision,
          builder: (_, value, child) => ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
            children: [
              Row(children: [
                const Expanded(child: Text('Notifikasi', style: TextStyle(
                  fontSize: 21, color: Colors.white, fontWeight: FontWeight.bold))),
                IconButton(onPressed: () => _refresh(force: true), tooltip: 'Muat ulang',
                  icon: const Icon(Icons.refresh, color: Colors.white)),
                IconButton(onPressed: () => Navigator.pop(sheet), tooltip: 'Tutup',
                  icon: const Icon(Icons.close, color: Colors.white)),
              ]),
              const Text('Terima kabar laporan baru di perangkat ini, termasuk saat tab ditutup.',
                style: TextStyle(color: Color(0xffd2e7dd))),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xff087d65),
                  foregroundColor: Colors.white, disabledForegroundColor: Colors.white70),
                onPressed: _busy || _loading || (!_active && _key.isEmpty) ? null : _toggle,
                icon: Icon(_active ? Icons.notifications_off_outlined : Icons.notifications_active_outlined),
                label: Text(_busy ? 'Memproses…' : _active
                  ? 'Nonaktifkan notifikasi' : 'Aktifkan notifikasi')),
              if (_active)
                TextButton.icon(onPressed: _busy || _loading ? null : _testDevice,
                  style: TextButton.styleFrom(foregroundColor: const Color(0xff90efd3)),
                  icon: const Icon(Icons.send_outlined),
                  label: const Text('Uji notifikasi di perangkat ini')),
              if (_info.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8),
                child: Text(_info, style: const TextStyle(color: Color(0xffffe1a4)))),
              TextButton(onPressed: () => Navigator.pop(sheet, 'reports'),
                child: const Text('Buka daftar laporan', style: TextStyle(color: Color(0xff90efd3)))),
              if (_items.isEmpty) Padding(padding: const EdgeInsets.all(20),
                child: Text(_loading ? 'Memuat…' : 'Belum ada notifikasi.',
                  textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70))),
              for (final n in _items) ...[
                const Divider(color: Colors.white24),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(n['isRead'] == true ? Icons.done : Icons.circle,
                    size: 12, color: const Color(0xff7ee2bd)),
                  title: Text(n['title'], style: const TextStyle(color: Colors.white,
                    fontWeight: FontWeight.w600)),
                  subtitle: Text(n['message'] + '\n' + _time(n['createdAt']),
                    style: const TextStyle(color: Color(0xffd2e7dd))),
                  onTap: () => Navigator.pop(sheet, n['id']),
                ),
              ],
            ],
          ),
        )),
      ),
    );
    if (!mounted || result == null) return;
    if (result == 'reports') {
      widget.onReports();
    } else {
      await _read(result);
    }
  }

  String _time(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    return d == null ? '' : d.toString().substring(0, 16);
  }

  @override
  Widget build(BuildContext context) {
    final count = _items.where((n) => n['isRead'] != true).length;
    return IconButton(
      tooltip: 'Notifikasi, ' + count.toString() + ' belum dibaca',
      onPressed: _show,
      icon: Badge(
        isLabelVisible: count > 0,
        label: Text(count.toString()),
        child: const Icon(Icons.notifications_none_rounded)),
    );
  }
}
