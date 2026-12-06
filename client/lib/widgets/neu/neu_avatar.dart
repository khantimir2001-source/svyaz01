import 'package:flutter/material.dart';
import '../../core/palette.dart';
import 'neu_container.dart';

class NeuAvatar extends StatelessWidget {
  const NeuAvatar({
    super.key,
    this.image,
    this.size = 56,
    this.label,
    this.isGroup = false,
  });

  final ImageProvider? image;
  final double size;
  final String? label;
  final bool isGroup;

  @override
  Widget build(BuildContext context) {
    final initial = (label ?? '').trim();
    return NeuContainer(
      circle: true,
      width: size,
      height: size,
      depth: 4,
      padding: const EdgeInsets.all(3),
      child: ClipOval(
        child: image != null
            ? Image(
                image: image!,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _fallback(initial))
            : _fallback(initial),
      ),
    );
  }

  Widget _fallback(String initial) => ColoredBox(
        color: Pal.c(0xFF351522),
        child: Center(
          child: initial.isNotEmpty
              ? Text(
                  initial.substring(0, 1).toUpperCase(),
                  style: TextStyle(
                    color: Pal.c(0xFFE7A0B8),
                    fontSize: size * .38,
                    fontWeight: FontWeight.w700,
                  ),
                )
              : Icon(
                  isGroup ? Icons.groups_rounded : Icons.person_rounded,
                  color: Pal.c(0xFFD36A8D),
                  size: size * .48,
                ),
        ),
      );
}
