import 'package:flutter/material.dart';

/// Reuses the dashboard photo, keeping the lane centered even at icon size.
class NeighborhoodLogo extends StatelessWidget {
  const NeighborhoodLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.3);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFF29454C),
        borderRadius: radius,
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: Colors.white, width: size >= 64 ? 2 : 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: Transform.scale(
        scale: 1.36,
        alignment: Alignment.bottomCenter,
        child: Image.asset(
          'assets/images/neighborhood.webp',
          fit: BoxFit.cover,
          alignment: const Alignment(0.2, 0),
          excludeFromSemantics: true,
          errorBuilder: (_, __, ___) => Icon(
            Icons.holiday_village_outlined,
            color: Colors.white,
            size: size * 0.48,
          ),
        ),
      ),
    );
  }
}
