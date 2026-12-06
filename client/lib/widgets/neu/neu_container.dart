import 'package:flutter/material.dart';
import '../../core/palette.dart';

/// Neumorphic surface used by the redesigned chats home screen.
/// Implemented with Flutter primitives so no extra package is required.
class NeuContainer extends StatelessWidget {
  const NeuContainer({
    super.key,
    this.child,
    this.radius = 18,
    this.inset = false,
    this.circle = false,
    this.padding,
    this.width,
    this.height,
    this.color,
    this.depth = 5,
    this.onTap,
  });

  final Widget? child;
  final double radius;
  final bool inset;
  final bool circle;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;
  final Color? color;
  final double depth;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final base = color ?? Pal.c(0xFF202027);
    final decoration = BoxDecoration(
      color: base,
      shape: circle ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: circle ? null : BorderRadius.circular(radius),
      border: Border.all(
        color: inset ? Pal.c(0xFF101015) : Pal.c(0xFF292932),
        width: 1,
      ),
      boxShadow: inset
          ? const []
          : [
              BoxShadow(
                color: Pal.c(0xFF050508).withOpacity(.72),
                offset: Offset(depth, depth),
                blurRadius: depth * 2,
              ),
              BoxShadow(
                color: Pal.c(0xFF353540).withOpacity(.35),
                offset: Offset(-depth / 2, -depth / 2),
                blurRadius: depth * 2,
              ),
            ],
    );
    final content = Container(
      width: width,
      height: height,
      padding: padding,
      decoration: decoration,
      child: child,
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      shape: circle
          ? const CircleBorder()
          : RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
      child: InkWell(
        customBorder: circle
            ? const CircleBorder()
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(radius)),
        onTap: onTap,
        child: content,
      ),
    );
  }
}
