import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';

/// Circular user profile avatar with smooth network image fade-in, cached
/// bitmap decoding, subtle monochrome ring border, and monogram fallback.
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.displayName,
    required this.size,
    this.photoUrl,
    this.borderWidth = 1.5,
    this.borderColor,
    this.onTap,
    this.semanticsLabel,
  });

  final String? photoUrl;
  final String displayName;
  final double size;
  final double borderWidth;
  final Color? borderColor;
  final VoidCallback? onTap;
  final String? semanticsLabel;

  static String initialsFor(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length == 1) {
      return parts.first
          .substring(0, math.min(2, parts.first.length))
          .toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final resolvedBorderColor = borderColor ?? Theme.of(context).dividerColor;
    final trimmedUrl = photoUrl?.trim();
    final hasPhoto = trimmedUrl != null && trimmedUrl.isNotEmpty;
    final initials = initialsFor(displayName);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeSize = (size * dpr).round().clamp(64, 256);

    final Widget fallback = ColoredBox(
      color: colors.surfaceSubtle,
      child: Center(
        child: initials.isEmpty
            ? Icon(
                Icons.person_outline_rounded,
                size: size * 0.52,
                color: colors.textSecondary,
              )
            : Text(
                initials,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontSize: (size * 0.36).clamp(10.0, 22.0),
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                      letterSpacing: 0.2,
                    ),
              ),
      ),
    );

    final Widget inner = hasPhoto
        ? Stack(
            fit: StackFit.expand,
            children: [
              fallback,
              Image.network(
                trimmedUrl,
                fit: BoxFit.cover,
                width: size,
                height: size,
                cacheWidth: decodeSize,
                cacheHeight: decodeSize,
                frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                  if (wasSynchronouslyLoaded) return child;
                  return AnimatedOpacity(
                    opacity: frame == null ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: child,
                  );
                },
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ],
          )
        : fallback;

    Widget avatar = Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(borderWidth > 0 ? borderWidth : 0),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: borderWidth > 0
            ? Border.all(color: resolvedBorderColor, width: borderWidth)
            : null,
      ),
      child: ClipOval(child: inner),
    );

    if (onTap != null) {
      avatar = Material(
        type: MaterialType.transparency,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: avatar,
        ),
      );
    }

    if (semanticsLabel != null) {
      avatar = Semantics(
        button: onTap != null,
        label: semanticsLabel,
        child: avatar,
      );
    }

    return avatar;
  }
}
