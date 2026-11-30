import 'package:material_ui/material_ui.dart';

/// Monochrome YT Flow logo widget rendering dedicated Light/Dark contrast assets.
class YtFlowLogo extends StatelessWidget {
  final double size;

  const YtFlowLogo({
    super.key,
    this.size = 96,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final assetPath = isDark
        ? 'assets/images/yt_flow_logo_dark.png'
        : 'assets/images/yt_flow_logo_light.png';

    return Image.asset(
      assetPath,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) {
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.12)
                : const Color(0xFF09090B).withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(size * 0.24),
          ),
          child: Icon(
            Icons.download_for_offline_rounded,
            size: size * 0.62,
            color: isDark ? Colors.white : const Color(0xFF09090B),
          ),
        );
      },
    );
  }
}
