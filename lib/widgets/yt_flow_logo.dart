import 'package:material_ui/material_ui.dart';

/// Monochrome YT Flow logo widget supporting both full wordmark and compact mark.
class YtFlowLogo extends StatelessWidget {
  final double size;
  final bool compactMark;
  final Color? color;

  const YtFlowLogo({
    super.key,
    this.size = 96,
    this.compactMark = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final tint = color ??
        (Theme.of(context).brightness == Brightness.dark
            ? Colors.white
            : const Color(0xFF09090B));

    final assetPath = compactMark
        ? 'assets/images/yt_flow_mark.png'
        : 'assets/images/yt_flow_logo.png';

    return Image.asset(
      assetPath,
      width: size,
      height: size,
      fit: BoxFit.contain,
      color: tint,
      colorBlendMode: BlendMode.srcIn,
      errorBuilder: (context, error, stackTrace) {
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(size * 0.24),
          ),
          child: Icon(
            Icons.download_for_offline_rounded,
            size: size * 0.62,
            color: tint,
          ),
        );
      },
    );
  }
}
