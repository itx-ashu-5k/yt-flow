import 'package:material_ui/material_ui.dart';

import '../core/constants/app_constants.dart';
import '../core/theme/app_theme.dart';
import 'yt_flow_logo.dart';

/// Classic NewPipe-style left navigation drawer with crimson pipe pattern header,
/// primary sections, YouTube Kiosk categories (Gaming, Music, Movies, Podcasts, Trending, Live),
/// and Pro / Refer / Settings links.
class NewPipeDrawer extends StatelessWidget {
  final int activeTab;
  final String activeKioskId;
  final int activeDownloadCount;
  final bool isPro;
  final ValueChanged<int> onSelectTab;
  final ValueChanged<String> onSelectKiosk;
  final VoidCallback onOpenPrivateFolder;
  final VoidCallback onOpenPro;
  final VoidCallback onOpenRefer;
  final VoidCallback onOpenSettings;

  const NewPipeDrawer({
    super.key,
    required this.activeTab,
    required this.activeKioskId,
    required this.activeDownloadCount,
    required this.isPro,
    required this.onSelectTab,
    required this.onSelectKiosk,
    required this.onOpenPrivateFolder,
    required this.onOpenPro,
    required this.onOpenRefer,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;

    return Drawer(
      child: Column(
        children: [
          // Red Pipe Header Banner matching NewPipe Screenshot
          SizedBox(
            height: 158,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Container(color: c.heroBackground),
                const CustomPaint(painter: _PipePatternPainter()),
                SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Row(
                          children: [
                            const YtFlowLogo(size: 36),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Text(
                                AppConstants.appName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      size: 14,
                                      color: Colors.white,
                                    ),
                                    SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        'YouTube • IG • FB',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              'v${AppConstants.appVersion}',
                              style: TextStyle(
                                color: Color(0xCCFFFFFF),
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 6),
              children: [
                _DrawerTile(
                  icon: Icons.tv_rounded,
                  label: 'Subscriptions',
                  selected: activeTab == 3,
                  onTap: () => onSelectTab(3),
                ),
                _DrawerTile(
                  icon: Icons.ondemand_video_rounded,
                  label: "What's New",
                  selected: activeTab == 0 && activeKioskId == 'trending',
                  onTap: () => onSelectKiosk('trending'),
                ),
                _DrawerTile(
                  icon: Icons.bookmark_rounded,
                  label: 'Bookmarked Playlists',
                  selected: activeTab == 3,
                  onTap: () => onSelectTab(3),
                ),
                _DrawerTile(
                  icon: Icons.download_rounded,
                  label: 'Downloads',
                  selected: activeTab == 1,
                  trailing: activeDownloadCount > 0
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: c.accent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$activeDownloadCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      : null,
                  onTap: () => onSelectTab(1),
                ),
                _DrawerTile(
                  icon: Icons.history_rounded,
                  label: 'History & Files',
                  selected: activeTab == 2,
                  onTap: () => onSelectTab(2),
                ),
                _DrawerTile(
                  icon: Icons.lock_outline_rounded,
                  label: 'Private Folder (PIN)',
                  onTap: onOpenPrivateFolder,
                ),
                const Divider(height: 14),
                _DrawerTile(
                  icon: Icons.sports_esports_rounded,
                  label: 'Gaming trends',
                  selected: activeTab == 0 && activeKioskId == 'gaming',
                  onTap: () => onSelectKiosk('gaming'),
                ),
                _DrawerTile(
                  icon: Icons.music_note_rounded,
                  label: 'Trending music',
                  selected: activeTab == 0 && activeKioskId == 'music',
                  onTap: () => onSelectKiosk('music'),
                ),
                _DrawerTile(
                  icon: Icons.movie_creation_rounded,
                  label: 'Trending movies and shows',
                  selected: activeTab == 0 && activeKioskId == 'movies',
                  onTap: () => onSelectKiosk('movies'),
                ),
                _DrawerTile(
                  icon: Icons.podcasts_rounded,
                  label: 'Trending podcasts',
                  selected: activeTab == 0 && activeKioskId == 'podcasts',
                  onTap: () => onSelectKiosk('podcasts'),
                ),
                _DrawerTile(
                  icon: Icons.local_fire_department_rounded,
                  label: 'Trending',
                  selected: activeTab == 0 && activeKioskId == 'trending',
                  onTap: () => onSelectKiosk('trending'),
                ),
                _DrawerTile(
                  icon: Icons.live_tv_rounded,
                  label: 'Live',
                  selected: activeTab == 0 && activeKioskId == 'live',
                  onTap: () => onSelectKiosk('live'),
                ),
                const Divider(height: 14),
                _DrawerTile(
                  icon: isPro
                      ? Icons.verified_rounded
                      : Icons.workspace_premium_rounded,
                  label: isPro ? 'YT Flow Pro Active' : 'Get Pro (2K/4K & Dubbed)',
                  onTap: onOpenPro,
                ),
                _DrawerTile(
                  icon: Icons.card_giftcard_rounded,
                  label: 'Refer 5 Friends (Free)',
                  onTap: onOpenRefer,
                ),
                _DrawerTile(
                  icon: Icons.settings_rounded,
                  label: 'Settings',
                  onTap: onOpenSettings,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DrawerTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final Widget? trailing;
  final VoidCallback onTap;

  const _DrawerTile({
    required this.icon,
    required this.label,
    this.selected = false,
    this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return ListTile(
      dense: true,
      selected: selected,
      selectedTileColor: c.accent.withValues(alpha: 0.14),
      leading: Icon(
        icon,
        size: 21,
        color: selected ? c.accent : c.ink.withValues(alpha: 0.85),
      ),
      title: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          color: selected ? c.accent : c.ink,
        ),
      ),
      trailing: trailing,
      onTap: onTap,
    );
  }
}

class _PipePatternPainter extends CustomPainter {
  const _PipePatternPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black.withValues(alpha: 0.12)
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke;

    for (double x = -20; x < size.width + 40; x += 48) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 20; y < size.height; y += 36) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
