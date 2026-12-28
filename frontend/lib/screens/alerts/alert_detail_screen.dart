import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../services/incident_location.dart';

import '../../widgets/safety_response_text.dart';
import '../../widgets/guardian_verification_badge.dart';
import '../../widgets/incident_sharing.dart';
import '../../widgets/neighborhood_logo.dart';

import '../../core/theme/nexus_guard_theme.dart';
import '../../services/alert_service.dart';
import '../../services/auth_service.dart';
import '../map/map_screen.dart';

class AlertDetailScreen extends StatefulWidget {
  final String alertId;

  const AlertDetailScreen({super.key, required this.alertId});

  @override
  State<AlertDetailScreen> createState() => _AlertDetailScreenState();
}

enum _DetailAction { response, status, delete }

class _AlertDetailScreenState extends State<AlertDetailScreen> {
  static const _timeout = Duration(seconds: 20);
  static const _statuses = ['AKTIF', 'DIPROSES', 'SELESAI', 'DIBATALKAN'];
  static const _responseStatuses = [
    'SAYA_BISA_BANTU',
    'MENUJU_LOKASI',
    'SUDAH_DI_LOKASI'
  ];

  final _responseNote = TextEditingController();
  Map<String, dynamic>? _alert;
  Map<String, dynamic>? _currentUser;
  bool _loading = true;
  Future<void>? _pendingLoad;
  bool _refreshing = false;
  bool _actionLoading = false;
  bool _confirming = false;
  bool _shareProfile = false;
  bool _selectingStatus = false;
  String? _loadError;
  String? _actionError;
  _DetailAction? _retryAction;
  String? _retryStatus;
  Timer? _pollingTimer;

  // A background read must not disable buttons or unfocus the note field.
  bool get _busy =>
      _loading || _refreshing || _actionLoading || _confirming || _selectingStatus;
  bool get _canInteract =>
      _alert != null && _loadError == null && _id(_currentUser?['id']) != null;

  @override
  void initState() {
    super.initState();
    _load();
    _pollingTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted && !_busy && ModalRoute.of(context)?.isCurrent != false) {
        _load(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _responseNote.dispose();
    super.dispose();
  }

  String? _id(dynamic value) {
    final result = value?.toString().trim();
    return result == null || result.isEmpty ? null : result;
  }

  bool _belongsToCurrentUser(Map<String, dynamic> item) {
    final currentId = _id(_currentUser?['id']);
    final user = item['user'];
    final nestedId = user is Map ? _id(user['id']) : null;
    final directId = _id(item['userId']);
    if (currentId == null || (directId == null && nestedId == null)) {
      return false;
    }
    return (directId == null || directId == currentId) &&
        (nestedId == null || nestedId == currentId);
  }

  bool get _isOwner => _alert != null && _belongsToCurrentUser(_alert!);

  List<Map<String, dynamic>> get _responses {
    final responses = _alert?['responses'];
    if (responses is! List) return [];
    return responses
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Map<String, dynamic>? get _latestOwnResponse {
    Map<String, dynamic>? latest;
    for (final response in _responses.where(_belongsToCurrentUser)) {
      final candidateTime =
          DateTime.tryParse(response['createdAt']?.toString() ?? '');
      final latestTime =
          DateTime.tryParse(latest?['createdAt']?.toString() ?? '');
      if (latest == null ||
          (candidateTime != null &&
              (latestTime == null || candidateTime.isAfter(latestTime)))) {
        latest = response;
      }
    }
    return latest;
  }

  Future<void> _load({bool silent = false}) {
    return _pendingLoad ??= _fetchDetail(silent: silent).whenComplete(() {
      _pendingLoad = null;
    });
  }

  Future<void> _fetchDetail({required bool silent}) async {
    if (!mounted) return;
    if (!silent) {
      setState(() {
        _loading = _alert == null;
        _refreshing = _alert != null;
      });
    }

    try {
      final user = await AuthService.getUser();
      if (!mounted) return;
      if (_id(user?['id']) != _id(_currentUser?['id'])) {
        setState(() => _currentUser = user);
      }

      final response =
          await AlertService.getAlertDetail(widget.alertId).timeout(_timeout);

      if (response['success'] != true) {
        throw _DetailFailure(
            _message(response, 'Detail laporan belum dapat dimuat.'));
      }

      if (response['data'] is! Map) {
        throw const _DetailFailure('Data detail laporan belum tersedia.');
      }

      final alert = Map<String, dynamic>.from(response['data'] as Map);
      if (!mounted) return;

      setState(() {
        _currentUser = user;
        _alert = alert;
        _loadError = null;
        _loading = false;
        _refreshing = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _loadError = _failureMessage(error,
            'Detail laporan belum dapat dimuat. Periksa koneksi lalu coba lagi.');
      });
    }
  }

  String _message(Map<String, dynamic> response, String fallback) {
    final message = response['message']?.toString().trim() ?? '';
    return message.isEmpty ? fallback : message;
  }

  String _failureMessage(Object error, String fallback) {
    if (error is _DetailFailure) return error.message;
    if (error is TimeoutException) {
      return 'Waktu koneksi habis. Periksa koneksi lalu coba lagi.';
    }
    return fallback;
  }

  void _failedAction(_DetailAction action, String? status, String message) {
    if (!mounted) return;
    setState(() {
      _actionError = message;
      _retryAction = action;
      _retryStatus = status;
    });
  }

  Future<void> _respond(String status) async {
    if (_busy || !_canInteract || !_responseStatuses.contains(status)) return;
    setState(() {
      _actionLoading = true;
      _actionError = null;
    });
    try {
      // Finish any earlier read before writing so it cannot overwrite a change.
      await _pendingLoad;
      if (!mounted || !_canInteract) return;
      final user = await AuthService.getUser();
      if (!mounted) return;
      setState(() => _currentUser = user);
      if (_id(user?['id']) == null) {
        throw const _DetailFailure(
            'Akun Anda belum tersedia. Muat ulang detail sebelum merespons.');
      }
      final note = _responseNote.text.trim();
      final response = await AlertService.respondToAlert(
        widget.alertId,
        status,
        note: note.isEmpty ? null : note,
        shareProfile: _shareProfile && _sharingAvailable,
      ).timeout(_timeout);
      if (!mounted) return;
      if (response['success'] != true) {
        throw _DetailFailure(
            _message(response, 'Respons belum berhasil dikirim.'));
      }
      _responseNote.clear();
      _shareProfile = false;
      setState(() {
        _retryAction = null;
        _retryStatus = null;
      });
      _showSnack('Respons terkirim. Pelapor dapat melihat bantuan Anda.');
      await _load(silent: true);
    } catch (error) {
      _failedAction(
          _DetailAction.response,
          status,
          _failureMessage(
              error, 'Respons belum berhasil dikirim. Silakan coba lagi.'));
    } finally {
      if (mounted) setState(() => _actionLoading = false);
    }
  }

  Future<void> _selectStatus() async {
    if (_busy || !_canInteract || !_isOwner) return;
    setState(() => _selectingStatus = true);
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
          child: SingleChildScrollView(
              child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text('Ubah status laporan',
                      style: Theme.of(context).textTheme.titleLarge)),
              for (final status in _statuses)
                ListTile(
                  key: ValueKey('detail-status-option-$status'),
                  title: Text(_statusLabel(status)),
                  leading:
                      Icon(_statusIcon(status), color: _statusColor(status)),
                  trailing: _alert?['status'] == status
                      ? const Icon(Icons.check_rounded,
                          color: NexusGuard.emerald)
                      : null,
                  onTap: () => Navigator.pop(context, status),
                ),
            ]),
      ))),
    );
    if (!mounted) return;
    setState(() => _selectingStatus = false);
    if (selected != null) await _updateStatus(selected);
  }

  Future<void> _updateStatus(String status) => _ownerMutation(status: status);
  Future<void> _deleteAlert() => _ownerMutation(delete: true);

  Future<void> _ownerMutation({String? status, bool delete = false}) async {
    if (_busy || !_canInteract) return;
    if (!_isOwner) {
      _showSnack(
          'Hanya pelapor yang dapat mengubah atau menghapus laporan ini.');
      return;
    }
    if (!delete && !_statuses.contains(status)) return;
    setState(() => _confirming = true);
    try {
      final confirmed = await _confirmDialog(delete: delete, status: status);
      if (!mounted || confirmed != true) return;
      await _pendingLoad;
      if (!mounted || !_canInteract) return;
      final user = await AuthService.getUser();
      if (!mounted || _actionLoading) return;
      setState(() => _currentUser = user);
      if (!_isOwner) {
        _failedAction(delete ? _DetailAction.delete : _DetailAction.status,
            status, 'Akses ditolak. Akun saat ini bukan pelapor laporan ini.');
        return;
      }
      setState(() {
        _confirming = false;
        _actionLoading = true;
        _actionError = null;
      });
      final response = delete
          ? await AlertService.deleteAlert(widget.alertId).timeout(_timeout)
          : await AlertService.updateStatus(widget.alertId, status!,
                  note: 'Status diubah oleh pelapor')
              .timeout(_timeout);
      if (!mounted) return;
      if (response['success'] != true) {
        throw _DetailFailure(_message(
            response,
            delete
                ? 'Laporan belum berhasil dihapus.'
                : 'Status belum berhasil diperbarui.'));
      }
      setState(() {
        _retryAction = null;
        _retryStatus = null;
      });
      if (delete) {
        _showSnack('Laporan berhasil dihapus.');
        Navigator.pop(context);
      } else {
        _showSnack(
            'Status laporan berhasil diubah menjadi ${_statusLabel(status)}.');
        await _load(silent: true);
      }
    } catch (error) {
      _failedAction(
          delete ? _DetailAction.delete : _DetailAction.status,
          status,
          _failureMessage(
              error,
              delete
                  ? 'Laporan belum berhasil dihapus. Silakan coba lagi.'
                  : 'Status belum berhasil diperbarui. Silakan coba lagi.'));
    } finally {
      if (mounted) {
        setState(() {
          _confirming = false;
          _actionLoading = false;
        });
      }
    }
  }

  Future<bool?> _confirmDialog({required bool delete, String? status}) {
    return showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              key: const ValueKey('detail-confirm-dialog'),
              title: Text(delete ? 'Hapus laporan?' : 'Ubah status laporan?'),
              content: Text(delete
                  ? 'Laporan, respons warga, dan analisis AI terkait akan dihapus. Tindakan ini tidak dapat dibatalkan.'
                  : 'Ubah status laporan menjadi ${_statusLabel(status)}?'),
              actions: [
                TextButton(
                    key: const ValueKey('detail-confirm-cancel'),
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Batal')),
                FilledButton(
                  key: ValueKey(delete
                      ? 'detail-confirm-delete'
                      : 'detail-confirm-status'),
                  style: FilledButton.styleFrom(
                      backgroundColor:
                          delete ? NexusGuard.red : NexusGuard.emerald),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(delete ? 'Hapus laporan' : 'Ubah status'),
                ),
              ],
            ));
  }

  void _retryFailedAction() {
    final action = _retryAction;
    if (_busy || action == null) return;

    switch (action) {
      case _DetailAction.response:
        if (_retryStatus != null) unawaited(_respond(_retryStatus!));
        return;
      case _DetailAction.status:
        if (_retryStatus != null) unawaited(_updateStatus(_retryStatus!));
        return;
      case _DetailAction.delete:
        unawaited(_deleteAlert());
        return;
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Map<String, dynamic>? get _latestAi {
    final summaries = _alert?['aiSummaries'];
    if (summaries is List && summaries.isNotEmpty && summaries.first is Map) {
      return Map<String, dynamic>.from(summaries.first as Map);
    }
    return null;
  }

  String? get _risk =>
      _latestAi?['riskLevel']?.toString() ?? _alert?['riskLevel']?.toString();

  bool get _provisionalRisk {
    if (_latestAi?['provisional'] == true) return true;
    final review = _latestAi?['photoReview'];
    return review is Map && review['provisional'] == true;
  }

  String _riskLabel(String? risk) {
    switch (risk) {
      case 'RENDAH':
        return 'Rendah';
      case 'SEDANG':
        return 'Sedang';
      case 'TINGGI':
        return 'Tinggi';
      case 'KRITIS':
        return 'Kritis';
      default:
        return 'Belum dinilai';
    }
  }

  Color _riskColor(String? risk) {
    switch (risk) {
      case 'RENDAH':
        return NexusGuard.emerald;
      case 'SEDANG':
        return NexusGuard.amber;
      case 'TINGGI':
      case 'KRITIS':
        return NexusGuard.red;
      default:
        return NexusGuard.muted;
    }
  }

  String _statusLabel(String? status) {
    switch (status) {
      case 'AKTIF':
        return 'Aktif';
      case 'DIPROSES':
        return 'Diproses';
      case 'SELESAI':
        return 'Selesai';
      case 'DIBATALKAN':
        return 'Dibatalkan';
      default:
        return 'Status belum tersedia';
    }
  }

  Color _statusColor(String? status) {
    switch (status) {
      case 'AKTIF':
        return NexusGuard.red;
      case 'DIPROSES':
        return NexusGuard.amber;
      case 'SELESAI':
        return NexusGuard.emerald;
      default:
        return NexusGuard.muted;
    }
  }

  IconData _statusIcon(String? status) {
    switch (status) {
      case 'AKTIF':
        return Icons.notifications_active_outlined;
      case 'DIPROSES':
        return Icons.pending_actions_rounded;
      case 'SELESAI':
        return Icons.check_circle_outline_rounded;
      case 'DIBATALKAN':
        return Icons.cancel_outlined;
      default:
        return Icons.info_outline_rounded;
    }
  }

  String _responseLabel(dynamic status) {
    switch (status?.toString()) {
      case 'SAYA_BISA_BANTU':
        return 'Bisa bantu';
      case 'MENUJU_LOKASI':
        return 'Menuju lokasi';
      case 'SUDAH_DI_LOKASI':
        return 'Sudah di lokasi';
      default:
        return status?.toString().replaceAll('_', ' ') ??
            'Respons belum tersedia';
    }
  }

  String _categoryName(Map<String, dynamic> alert) {
    final custom = alert['customCategory']?.toString().trim() ?? '';
    if (custom.isNotEmpty) return custom;
    final category = alert['category'];
    return category is Map
        ? _value(category['name'], fallback: 'Laporan lingkungan')
        : 'Laporan lingkungan';
  }

  String _value(dynamic value, {String fallback = 'Belum tersedia'}) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  double? _coordinate(dynamic value, {required bool latitude}) {
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    final limit = latitude ? 90 : 180;
    return parsed != null &&
            parsed.isFinite &&
            parsed >= -limit &&
            parsed <= limit
        ? parsed
        : null;
  }

  void _openMap() {
    final alert = _alert;
    if (alert == null) return;
    final latitude = _coordinate(alert['latitude'], latitude: true);
    final longitude = _coordinate(alert['longitude'], latitude: false);
    if (latitude == null || longitude == null) return;
    Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => MapScreen(
                  initialAlertId: widget.alertId,
                  initialLatitude: latitude,
                  initialLongitude: longitude,
                )));
  }

  TextStyle _text(
          {double size = 14,
          FontWeight weight = FontWeight.w400,
          Color? color,
          double height = 1.5}) =>
      (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
        fontSize: size,
        fontWeight: weight,
        color: color ?? NexusGuard.slate,
        height: height,
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey('detail-screen'),
      backgroundColor: NexusGuard.slate,
      appBar: AppBar(
        title: Text('Detail Laporan',
            style:
                _text(size: 18, weight: FontWeight.w700, color: Colors.white)),
        backgroundColor: NexusGuard.slate,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        elevation: 0,
        actions: [
          IconButton(
              key: const ValueKey('detail-refresh'),
              tooltip: 'Perbarui detail',
              onPressed: _busy ? null : () => _load(),
              icon: const Icon(Icons.refresh_rounded))
        ],
      ),
      bottomNavigationBar: _alert != null && _isOwner ? _ownerActions() : null,
      body: Container(
        key: const ValueKey('detail-surface'),
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
            color: NexusGuard.ivory,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: RefreshIndicator(
            onRefresh: () => _busy ? Future<void>.value() : _load(),
            color: NexusGuard.emerald,
            child: LayoutBuilder(builder: (context, viewport) {
              final waiting = _alert == null;
              return SingleChildScrollView(
                key: const ValueKey('detail-scroll'),
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: viewport.maxHeight),
                  child: Align(
                    alignment: waiting ? Alignment.center : Alignment.topCenter,
                    child: Container(
                      width: double.infinity,
                      constraints: BoxConstraints(maxWidth: waiting ? 640 : 952),
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
                      child: _loading ? _loadingPreview(viewport.maxHeight) : _content(),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _loadingPreview(double height) {
    Widget line(double length, [double thickness = 11]) => FractionallySizedBox(
          widthFactor: length,
          child: Container(
            height: thickness,
            decoration: BoxDecoration(
              color: NexusGuard.bg2,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        );

    return Column(
      key: const ValueKey('detail-loading'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: _card(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const NeighborhoodLogo(size: 46),
                const SizedBox(width: 12),
                Expanded(child: Text('Memuat detail laporan',
                    style: _text(size: 17, weight: FontWeight.w700))),
              ]),
              const SizedBox(height: 16),
              ClipRRect(borderRadius: BorderRadius.circular(4),
                child: const LinearProgressIndicator(
                  color: NexusGuard.emerald, backgroundColor: NexusGuard.bg2,
                  minHeight: 4)),
            ],
          )),
        ),
        if (height >= 420)
          ExcludeSemantics(child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 14),
              _card(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  line(.26, 19),
                  const SizedBox(height: 14),
                  Container(
                    height: (height * .21).clamp(80.0, 218.0).toDouble(),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: NexusGuard.bg2,
                    ),
                    child: const Center(child: Icon(Icons.photo_outlined,
                        size: 38, color: Color(0xFFC8D9D3))),
                  ),
                  const SizedBox(height: 16),
                  line(.76, 18),
                  const SizedBox(height: 18),
                  line(1),
                  const SizedBox(height: 9),
                  line(.56),
                ],
              )),
              for (final limit in [620, 770, 960])
                if (height >= limit) ...[
                  const SizedBox(height: 12),
                  _card(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      line(.38, 15),
                      const SizedBox(height: 14),
                      line(.93),
                      const SizedBox(height: 9),
                      line(.64),
                    ],
                  )),
                ],
            ],
          )),
      ],
    );
  }

  Widget _content() {
    if (_alert == null) {
      return _errorCard();
    }
    final alert = _alert!;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_loadError != null) ...[
        _notice(
            key: 'detail-error',
            message:
                'Pembaruan belum berhasil: $_loadError Data terakhir masih ditampilkan.',
            retryKey: 'detail-retry',
            onRetry: _busy ? null : () => _load()),
        const SizedBox(height: 14),
      ],
      if (_refreshing)
        const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: LinearProgressIndicator(
                minHeight: 2, color: NexusGuard.emerald)),
      _hero(alert),
      const SizedBox(height: 16),
      _aiSummary(),
      const SizedBox(height: 12),
      _aiAdvice(),
      const SizedBox(height: 12),
      if (alert['verificationStatus'] != 'TERVERIFIKASI') ...[
        IncidentCaution(alert['verificationStatus']?.toString()),
        const SizedBox(height: 10),
      ],
      _locationCard(alert),
      const SizedBox(height: 16),
      _reporterCard(alert),
      const SizedBox(height: 16),
      if (_actionError != null) ...[
        _notice(
            key: 'detail-action-error',
            message: _actionError!,
            retryKey: 'detail-action-retry',
            onRetry: _busy ? null : _retryFailedAction),
        const SizedBox(height: 16),
      ],
      _responsePanel(),
      const SizedBox(height: 16),
      _responders(),
      const SizedBox(height: 18),
      Text('Detail diperbarui otomatis setiap 8 detik.',
          textAlign: TextAlign.center,
          style: _text(size: 11, color: NexusGuard.muted)),
    ]);
  }

  Widget _errorCard() {
    return _card(
        key: 'detail-error',
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Column(children: [
            const Icon(Icons.cloud_off_outlined,
                  size: 32, color: NexusGuard.muted),
            const SizedBox(height: 16),
            Text('Detail belum tersedia',
                textAlign: TextAlign.center,
                style: _text(size: 18, weight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(_loadError ?? 'Laporan belum dapat dimuat.',
                textAlign: TextAlign.center,
                style: _text(color: NexusGuard.muted)),
            Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: OutlinedButton.icon(
                      key: const ValueKey('detail-retry'),
                      onPressed: _busy ? null : () => _load(),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Coba lagi'))),
          ]),
        ));
  }

  Widget _card({String? key, required Widget child, Color? color}) => Container(
        key: key == null ? null : ValueKey(key),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: color ?? NexusGuard.panel,
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: NexusGuard.border)),
        child: child,
      );

  Widget _sectionTitle(String title, IconData icon) => Row(children: [
        Icon(icon, size: 22, color: NexusGuard.emerald),
        const SizedBox(width: 10),
        Expanded(
            child:
                Text(title, style: _text(size: 17, weight: FontWeight.w700))),
      ]);

  Widget _chip(String label, Color color, {IconData? icon}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(30)),
        child: Text.rich(
            TextSpan(children: [
              if (icon != null)
                WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: Icon(icon, size: 14, color: color))),
              TextSpan(text: label),
            ]),
            style: _text(size: 12, weight: FontWeight.w600, color: color)),
      );

  Widget _hero(Map<String, dynamic> alert) {
    final status = alert['status']?.toString();
    final photo = [alert['photoUrl'], alert['image']]
        .map((value) => value?.toString().trim() ?? '')
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        _chip(_statusLabel(status), _statusColor(status),
            icon: _statusIcon(status)),
        const SizedBox(width: 10),
        Expanded(
            child: Tooltip(
                message: 'ID: ${widget.alertId}',
                child: Text('ID: ${widget.alertId}',
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _text(size: 10, color: NexusGuard.muted)))),
      ]),
      if (photo.isNotEmpty) ...[
        const SizedBox(height: 15),
        ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
                key: const ValueKey('detail-photo'),
                width: double.infinity,
                height: MediaQuery.sizeOf(context).width >= 800 ? 320 : 185,
                child: _photo(photo))),
      ],
      const SizedBox(height: 16),
      Text(_value(alert['title'], fallback: 'Laporan lingkungan'),
          key: const ValueKey('detail-title'),
          style: _text(size: 23, weight: FontWeight.w800, height: 1.3)),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _chip(_categoryName(alert), NexusGuard.emerald,
            icon: Icons.category_outlined),
        _chip(_provisionalRisk
            ? 'Risiko sementara: ${_riskLabel(_risk)}'
            : 'Risiko: ${_riskLabel(_risk)}', _riskColor(_risk)),
      ]),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: GuardianVerificationBadge(alert['verificationStatus']?.toString()),
      ),
      const SizedBox(height: 10),
      Text(
        'Status verifikasi ditentukan petugas. Analisis AI hanya sebagai informasi pendukung.',
        style: _text(size: 11, color: NexusGuard.muted),
      ),
      const SizedBox(height: 14),
      Text(_value(alert['description'], fallback: 'Deskripsi belum tersedia.'),
          style: _text(color: NexusGuard.muted)),
    ]);
  }

  Widget _photo(String source) {
    Widget unavailable() => ColoredBox(
        color: const Color(0xFFE8EFE9),
        child: Center(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.broken_image_outlined,
                size: 30, color: NexusGuard.muted),
            const SizedBox(height: 8),
            Text('Foto tidak dapat ditampilkan',
                style: _text(size: 12, color: NexusGuard.muted)),
          ],
        )));
    try {
      if (source.startsWith('data:image/')) {
        final bytes = Uri.parse(source).data?.contentAsBytes();
        if (bytes != null) {
          return Image.memory(bytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => unavailable());
        }
      } else if (source.startsWith('http://') ||
          source.startsWith('https://')) {
        return Image.network(source,
            fit: BoxFit.cover, errorBuilder: (_, __, ___) => unavailable());
      }
    } catch (_) {
      return unavailable();
    }
    return unavailable();
  }

  Widget _reportHeading(String title) => Semantics(
        header: true,
        child: Text(title, style: _text(size: 17, weight: FontWeight.w700)),
      );

  Widget _aiSummary() {
    final ai = _latestAi;
    final summary = ai?['summary'] ?? _alert?['aiSummary'];
    final photo = ai?['photoReview'];
    final textOnly = photo is Map && (photo['match'] == null ||
        !photo.containsKey('provisional'));
    final reason = ai?['riskReason']?.toString().trim() ?? '';
    final urgency = switch (ai?['urgency']) {
      'DARURAT' => 'Darurat',
      'SEGERA' => 'Perlu segera diperiksa',
      'PANTAU' => 'Pantau perkembangan',
      _ => null,
    };
    return _card(
      key: 'detail-ai-summary',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _reportHeading('Analisis AI'),
        if (textOnly) ...[
          const SizedBox(height: 6),
          Text('Penilaian risiko ini hanya menggunakan teks laporan.',
              style: _text(size: 13, color: NexusGuard.muted)),
        ],
        const SizedBox(height: 10),
        SafetyResponseText(
          _value(summary,
              fallback: 'Analisis AI belum tersedia untuk laporan ini.'),
          style: _text(),
        ),
        if (reason.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Alasan penilaian risiko',
              style: _text(size: 14, weight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(reason, style: _text()),
        ],
        if (urgency != null) ...[
          const SizedBox(height: 12),
          Text('Urgensi penanganan: $urgency',
              style: _text(
                size: 14, weight: FontWeight.w700,
                color: ai?['urgency'] == 'DARURAT' ? NexusGuard.red : NexusGuard.slate,
              )),
        ],
      ]),
    );
  }

  Widget _aiAdvice() {
    final ai = _latestAi;
    final review = ai?['photoReview'];
    final hasPhoto = [_alert?['photoUrl'], _alert?['image']]
        .any((value) => value is String && value.trim().isNotEmpty);
    return _card(
      key: 'detail-ai-advice',
      color: const Color(0xFFE9F3E8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _reportHeading('Saran Tindakan'),
        const SizedBox(height: 10),
        SafetyResponseText(
          _value(ai?['recommendedAction'],
              fallback: 'Jika ada bahaya langsung, hubungi layanan darurat '
                  'dari tempat aman tanpa menunggu hasil analisis.'),
          style: _text(),
        ),
        if (hasPhoto && review is Map) ...[
          const Divider(height: 28, color: NexusGuard.border),
          _reportHeading('Pemeriksaan Foto'),
          const SizedBox(height: 10),
          Text(switch (review['origin']) {
            'C2PA_AI' => 'Riwayat digital foto mencatat penggunaan AI generatif.',
            'C2PA_DECLARED' => 'Berkas mencantumkan penggunaan AI. Sumber keterangan ini belum terverifikasi.',
            'INDIKASI' => 'Ada tanda visual yang mungkin berkaitan dengan pembuatan atau penyuntingan gambar oleh AI. Perlu pemeriksaan petugas.',
            'TIDAK_TAMPAK' => 'Tidak tampak tanda pembuatan gambar oleh AI. Keaslian foto tetap belum terkonfirmasi.',
            'TIDAK_DIPERIKSA' => 'Pelapor tidak meminta pemeriksaan foto.',
            'GAGAL' => 'Foto belum dapat diperiksa. Penilaian risiko tetap menggunakan isi laporan.',
            _ => 'Keaslian foto belum dapat dipastikan.',
          }, style: _text()),
          if (review['match'] != null) ...[
            const SizedBox(height: 8),
            Text(switch (review['match']) {
              'SESUAI' => 'Isi foto tampak sesuai dengan uraian kejadian.',
              'BERBEDA' => 'Isi foto tampak berbeda dari uraian kejadian. Periksa kembali lampiran.',
              _ => 'Kesesuaian foto dengan uraian kejadian belum dapat dinilai.',
            }, style: _text(size: 14, weight: FontWeight.w600)),
          ],
        ],
      ]),
    );
  }

  Widget _locationCard(Map<String, dynamic> alert) {
    final approximate = alert['locationApproximate'] == true;
    final validCoordinates =
        _coordinate(alert['latitude'], latitude: true) != null &&
            _coordinate(alert['longitude'], latitude: false) != null;
    return Material(
      color: NexusGuard.panel,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(17),
          side: const BorderSide(color: NexusGuard.border)),
      child: InkWell(
        key: const ValueKey('detail-location'),
        onTap: validCoordinates ? _openMap : null,
        borderRadius: BorderRadius.circular(17),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.location_on_outlined, color: NexusGuard.emerald),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text('Lokasi Kejadian',
                      style: _text(size: 16, weight: FontWeight.w700)),
                  const SizedBox(height: 5),
                  Text(
                      _value(alert['address'],
                          fallback: 'Alamat belum tersedia'),
                      style: _text(size: 12)),
                  const SizedBox(height: 5),
                  Text(
                      approximate
                          ? 'Lokasi perkiraan • bukan titik GPS tepat. '
                            'Jangan gunakan untuk menuju lokasi tanpa koordinasi.'
                          : validCoordinates
                              ? '${alert['latitude']}, ${alert['longitude']}'
                              : 'Koordinat belum tersedia',
                      style: _text(size: 11, color: NexusGuard.muted)),
                  if (validCoordinates && incidentSource(alert) != null) ...[
                    const SizedBox(height: 4),
                    Text(incidentSource(alert)!,
                        style: _text(size: 12, color: NexusGuard.slate)),
                  ],
                ])),
            if (approximate)
              const Icon(Icons.info_outline_rounded,
                  color: NexusGuard.amber)
            else if (validCoordinates)
              const Icon(Icons.chevron_right_rounded,
                  color: NexusGuard.emerald),
          ]),
        ),
      ),
    );
  }

  List<Widget> _contacts(Map user) {
    final image = user['image']?.toString() ?? '';
    Uint8List? bytes;
    if (image.startsWith('data:image/')) {
      try {
        bytes = Uri.parse(image).data?.contentAsBytes();
      } on FormatException {
        // An invalid photo should never block emergency contact details.
      }
    }
    final remote = image.startsWith('https://') ? Uri.tryParse(image) : null;
    final hasRemote = remote != null && remote.scheme == 'https' && remote.host.isNotEmpty;
    final contact = ['phone', 'email', 'address'].any(
        (field) => _value(user[field], fallback: '').isNotEmpty);
    return [
      if (bytes != null)
        Padding(padding: const EdgeInsets.only(bottom: 10),
          child: ClipOval(child: SizedBox.square(dimension: 56,
            child: Image.memory(bytes,
              fit: BoxFit.cover, errorBuilder: (_, __, ___) =>
                const Icon(Icons.person_outline))))),
      if (hasRemote)
        Padding(padding: const EdgeInsets.only(bottom: 10),
          child: ClipOval(child: Image.network(image, width: 56, height: 56,
            fit: BoxFit.cover, errorBuilder: (_, __, ___) =>
              const Icon(Icons.person_outline)))),
      if (contact || user['sharedProfile'] == true) ...[
        _info('Telepon', user['phone']),
        _info('Email', user['email']),
        _info('Alamat profil', user['address']),
      ] else
        Text('Kontak pribadi tidak dibagikan.',
            style: _text(size: 12, color: NexusGuard.muted)),
    ];
  }

  Widget _reporterCard(Map<String, dynamic> alert) {
    final reporter =
        alert['user'] is Map ? alert['user'] as Map : <String, dynamic>{};
    return _card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle('Pelapor', Icons.person_outline_rounded),
      const SizedBox(height: 14),
      _info('Nama', reporter['name']),
      _info('Peran', reporter['role']),
      ..._contacts(reporter),
    ]));
  }

  bool get _sharingAvailable =>
      ['AKTIF', 'DIPROSES'].contains(_alert?['status']) &&
      _alert?['verificationStatus'] != 'DITOLAK' &&
      _alert?['isPublic'] != false && _alert?['isFalseAlarm'] != true;

  Widget _responsePanel() {
    final latest = _latestOwnResponse;
    final currentId = _id(_currentUser?['id']);
    return _card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle('Respons Anda', Icons.volunteer_activism_outlined),
      const SizedBox(height: 10),
      Text(
          _alert?['verificationStatus'] == 'TERVERIFIKASI'
            ? 'Beri tahu pelapor bila Anda dapat membantu. Koordinasikan dengan petugas.'
            : 'Jangan mendekati lokasi. Anda tetap bisa menawarkan bantuan dari tempat aman.',
          style: _text(size: 12, color: NexusGuard.muted)),
      if (latest != null)
        Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
                'Respons terbaru Anda: ${_responseLabel(latest['responseStatus'])}',
                key: const ValueKey('detail-my-response'),
                style: _text(
                    size: 13,
                    weight: FontWeight.w700,
                    color: NexusGuard.emerald))),
      const SizedBox(height: 14),
      if (currentId == null)
        Text('Akun Anda belum tersedia. Muat ulang detail untuk merespons.',
            style: _text(color: NexusGuard.muted))
      else ...[
        TextField(
            key: const ValueKey('detail-response-note'),
            controller: _responseNote,
            enabled: !_busy && _canInteract,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
                labelText: 'Catatan',
                hintText: 'Informasi bantuan yang dapat Anda berikan')),
        const SizedBox(height: 12),
        if (_sharingAvailable)
          ShareOption(
            key: const Key('share-responder-profile'),
            title: 'Bagikan profil saya pada respons ini',
            description: 'Pelapor dan pengguna yang masuk di lingkungan ini dapat melihat nama, foto, peran, telepon, email dan alamat profil terbaru selama laporan aktif atau diproses. Jika wilayah belum dibagi, ini mencakup semua akun aktif.',
            value: _shareProfile,
            onChanged: _busy || !_canInteract ? null
              : (v) => setState(() => _shareProfile = v),
          ),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final status in _responseStatuses)
            OutlinedButton(
              key: ValueKey('detail-response-$status'),
              onPressed: _busy || !_canInteract ? null : () => _respond(status),
              style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  backgroundColor: latest?['responseStatus'] == status
                      ? NexusGuard.emerald.withValues(alpha: 0.08)
                      : null),
              child: Text(_responseLabel(status),
                  style: const TextStyle(fontSize: 12),
                  textAlign: TextAlign.center),
            ),
        ]),
      ],
      if (_actionLoading)
        const Padding(
            padding: EdgeInsets.only(top: 14),
            child: LinearProgressIndicator(
                key: ValueKey('detail-action-loading'),
                minHeight: 3,
                color: NexusGuard.emerald)),
    ]));
  }

  Widget _responders() {
    final responses = _responses;
    return _card(
        key: 'detail-responders',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _sectionTitle('Riwayat Respons (${responses.length})',
              Icons.people_outline_rounded),
          const SizedBox(height: 12),
          if (responses.isEmpty)
            Text('Belum ada warga yang merespons laporan ini.',
                style: _text(color: NexusGuard.muted))
          else
            for (final response in responses)
              Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _responseRow(response)),
        ]));
  }

  Widget _responseRow(Map<String, dynamic> response) {
    final user =
        response['user'] is Map ? response['user'] as Map : <String, dynamic>{};
    final own = _belongsToCurrentUser(response);
    final note = response['note']?.toString().trim() ?? '';
    return Container(
      key: ValueKey('detail-response-row-${response['id']}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: NexusGuard.ivory, borderRadius: BorderRadius.circular(13)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            '${_value(user['name'], fallback: 'Warga')}${own ? ' (Anda)' : ''}',
            style: _text(weight: FontWeight.w700)),
        const SizedBox(height: 6),
        _chip(_responseLabel(response['responseStatus']), NexusGuard.emerald),
        const SizedBox(height: 9),
        _info('Peran', user['role']),
        ..._contacts(user),
        if (note.isNotEmpty) _info('Catatan', note),
      ]),
    );
  }

  Widget _info(String label, dynamic value) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 75,
              child:
                  Text(label, style: _text(size: 12, color: NexusGuard.muted))),
          const SizedBox(width: 8),
          Expanded(child: SelectionArea(child: Text(_value(value), style: _text(size: 12)))),
        ]),
      );

  Widget _notice(
          {required String key,
          required String message,
          required String retryKey,
          required VoidCallback? onRetry}) =>
      _card(
          key: key,
          color: const Color(0xFFFFF4E3),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(message, style: _text(size: 13)),
            const SizedBox(height: 8),
            TextButton.icon(
                key: ValueKey(retryKey),
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Coba lagi')),
          ]));

  Widget _ownerActions() => Material(
        color: NexusGuard.panel,
        elevation: 4,
        child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 920),
                    child: Row(
                        key: const ValueKey('detail-owner-actions'),
                        children: [
                          Expanded(
                              child: OutlinedButton(
                                  key: const ValueKey('detail-update-status'),
                                  onPressed: _busy || !_canInteract
                                      ? null
                                      : _selectStatus,
                                  style: OutlinedButton.styleFrom(
                                      side: const BorderSide(
                                          color: NexusGuard.emerald),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 13)),
                                  child: const Text('Ubah status',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 13)))),
                          const SizedBox(width: 12),
                          Expanded(
                              child: FilledButton(
                                  key: const ValueKey('detail-delete-alert'),
                                  onPressed: _busy || !_canInteract
                                      ? null
                                      : _deleteAlert,
                                  style: FilledButton.styleFrom(
                                      backgroundColor: NexusGuard.red,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 13)),
                                  child: const Text('Hapus',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 13)))),
                        ]),
                  )),
            )),
      );
}

class _DetailFailure implements Exception {
  final String message;
  const _DetailFailure(this.message);
}
