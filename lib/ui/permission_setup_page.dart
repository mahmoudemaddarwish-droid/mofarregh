import 'package:material_ui/material_ui.dart';

import '../services/overlay_controller.dart';

/// The three Android permissions the floating card needs, explained in one
/// short screen and requested in order. Opened from a share or from the home
/// banner, and it reports back whether the overlay is ready.
Future<bool> showPermissionSetup(
  BuildContext context,
  OverlayController overlay,
) async {
  final ready = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => PermissionSetupPage(overlay: overlay),
    ),
  );
  return ready ?? false;
}

class PermissionSetupPage extends StatefulWidget {
  const PermissionSetupPage({super.key, required this.overlay});

  final OverlayController overlay;

  @override
  State<PermissionSetupPage> createState() => _PermissionSetupPageState();
}

class _PermissionSetupPageState extends State<PermissionSetupPage> {
  bool _overlay = false;
  bool _notifications = false;
  bool _battery = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final overlayOk = await widget.overlay.canDraw();
    final notificationsOk = await widget.overlay.canPostNotifications();
    final batteryOk = await widget.overlay.isIgnoringBattery();
    if (!mounted) return;
    setState(() {
      _overlay = overlayOk;
      _notifications = notificationsOk;
      _battery = batteryOk;
    });
  }

  Future<void> _askOverlay() async {
    setState(() => _busy = true);
    await widget.overlay.requestPermission();
    // The user leaves for the system screen; give them time to come back.
    await Future<void>.delayed(const Duration(seconds: 1));
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _askNotifications() async {
    setState(() => _busy = true);
    await widget.overlay.requestNotifications();
    await Future<void>.delayed(const Duration(seconds: 1));
    if (!mounted) return;
    setState(() => _busy = false);
    await _refresh();
  }

  Future<void> _askBattery() async {
    setState(() => _busy = true);
    await widget.overlay.requestBatteryExemption();
    await Future<void>.delayed(const Duration(seconds: 1));
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _done() async {
    await _refresh();
    if (!mounted) return;
    Navigator.of(context).pop(_overlay);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('إعداد أول مرة — خطوة ٢ من ٢: الصلاحيات')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text(
            'دلوقتي صلاحيات الكارت اللي بيظهر فوق واتساب وانت لسه فيه. '
            'دي آخر خطوة، والتطبيق مش هيسأل تاني بعدها.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          _PermissionTile(
            icon: Icons.picture_in_picture_alt_outlined,
            title: 'الظهور فوق التطبيقات',
            body: 'دي اللي بتخلي الكارت يظهر فوق واتساب.',
            granted: _overlay,
            onAsk: _busy ? null : _askOverlay,
          ),
          const SizedBox(height: 10),
          _PermissionTile(
            icon: Icons.notifications_active_outlined,
            title: 'الإشعارات',
            body: 'أندرويد بيطلب إشعار للخدمة اللي بتشغّل الطبقة.',
            granted: _notifications,
            onAsk: _busy ? null : _askNotifications,
          ),
          const SizedBox(height: 10),
          _PermissionTile(
            icon: Icons.battery_saver_outlined,
            title: 'استثناء من توفير البطارية',
            body: 'عشان النظام ما يقفلش التفريغ وانت في تطبيق تاني.',
            granted: _battery,
            onAsk: _busy ? null : _askBattery,
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _busy ? null : _done,
            child: Text(_overlay ? 'تمام، كمّل' : 'كمّل من غير الطبقة'),
          ),
          const SizedBox(height: 10),
          Text(
            'لو رجعت من غير ما تفعّل، التفريغ هيكمل عادي وهتلاقيه في القائمة، '
            'بس الكارت مش هيظهر فوق واتساب.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.body,
    required this.granted,
    required this.onAsk,
  });

  final IconData icon;
  final String title;
  final String body;
  final bool granted;
  final VoidCallback? onAsk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, color: granted ? theme.colorScheme.primary : null),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(body, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (granted)
              Icon(Icons.check_circle, color: theme.colorScheme.primary)
            else
              TextButton(onPressed: onAsk, child: const Text('فعّل')),
          ],
        ),
      ),
    );
  }
}
