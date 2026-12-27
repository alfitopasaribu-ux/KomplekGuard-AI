import 'package:flutter/material.dart';

import '../core/theme/nexus_guard_theme.dart';

class ShareOption extends StatelessWidget {
  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const ShareOption({
    super.key,
    this.title = 'Bagikan profil saya',
    this.description = 'Nama, foto, peran, telepon, email dan alamat profil terbaru dapat dilihat pengguna yang masuk di lingkungan ini selama laporan aktif atau diproses. Alamat profil bisa berbeda dari lokasi kejadian.',
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: NexusGuard.emerald,
      value: value,
      onChanged: onChanged == null ? null : (v) => onChanged!(v == true),
      title: Text(
        title,
        style: const TextStyle(
          color: NexusGuard.slate,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Text(
        description,
        style: const TextStyle(
          color: NexusGuard.muted,
          fontSize: 12,
          height: 1.45,
        ),
      ),
    ),
  );
}

class IncidentCaution extends StatelessWidget {
  final String? status;
  const IncidentCaution(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    if (status == 'TERVERIFIKASI') return const SizedBox.shrink();
    final rejected = status == 'DITOLAK';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: rejected ? const Color(0xffffe9e9) : const Color(0xfffff4dd),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 20,
            color: Color(0xff804208),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              rejected
                  ? 'Admin menolak laporan ini. Jangan mendekati lokasi atau menyebarkan informasi ini.'
                  : 'Admin belum memverifikasi laporan ini. Informasi bisa keliru atau fiktif. Jangan mendekati lokasi. Tunggu konfirmasi admin dan koordinasikan bantuan dengan petugas.',
              style: const TextStyle(
                color: Color(0xff683505),
                fontSize: 13,
                height: 1.45,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
