import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import 'backup_screen.dart';
import 'dashboard_screen.dart';
import 'dues_screen.dart';
import 'export_screen.dart';
import 'import_screen.dart';
import '../services/push_service.dart';
import 'model_detail_screen.dart';
import 'model_editor_screen.dart';
import 'notifications_screen.dart';
import 'offers_screen.dart';
import 'orders_screen.dart';
import 'price_list_screen.dart';
import 'retailers_screen.dart';
import 'settings_screen.dart';
import 'stock_screen.dart';

/// Bottom navigation (horizontally scrollable, so all tabs fit):
/// Dashboard / Price List / Notifications / Offers /
/// Stock / Orders / Retailers / Dues / Import / Export / Backup /
/// Settings (staff). Retailers see Dashboard + Price List +
/// Notifications + Offers + Orders (own) + Dues (own) + Settings.
/// The bell (AppBar) and the Notifications tab both show the unread
/// count as a badge.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final p = context.read<AppProvider>();
      await p.loadProfile();
      await p.refresh();
      p.subscribeNotifications();
      await p.loadNotifications();
      // Opened from a push / local notification? Go to that model.
      final pendingId = PushService.pendingModelId;
      if (pendingId != null && pendingId.isNotEmpty && mounted) {
        PushService.pendingModelId = null;
        final model = await p.fetchModelById(pendingId);
        if (model != null && mounted) {
          Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => ModelDetailScreen(model: model)),
          );
        }
      }
    });
  }

  /// Index of the Notifications tab (depends on role).
  int get _notifIndex => 2;

  Widget _bellIcon(int unread) {
    final icon = const Icon(Icons.notifications);
    return unread > 0
        ? Badge(label: Text('$unread'), child: icon)
        : icon;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final isRetailer = provider.role.name == 'retailer';
    final unread = provider.unreadCount;
    final pages = <Widget>[
      const DashboardScreen(),
      const PriceListScreen(),
      const NotificationsScreen(),
      const OffersScreen(),
      if (!isRetailer) const StockScreen(),
      const OrdersScreen(),
      if (!isRetailer) const RetailersScreen(),
      const DuesScreen(),
      if (!isRetailer) const ImportScreen(),
      if (!isRetailer) const ExportScreen(),
      if (!isRetailer) const BackupScreen(),
      const SettingsScreen(),
    ];
    final items = <_NavItem>[
      const _NavItem(icon: Icons.dashboard, label: 'ড্যাশবোর্ড'),
      const _NavItem(icon: Icons.list, label: 'প্রাইস লিস্ট'),
      _NavItem(icon: Icons.notifications, label: 'নোটিফিকেশন', badge: unread),
      const _NavItem(icon: Icons.local_offer, label: 'অফার'),
      if (!isRetailer)
        const _NavItem(icon: Icons.inventory_2, label: 'স্টক'),
      const _NavItem(icon: Icons.receipt_long, label: 'অর্ডার'),
      if (!isRetailer)
        const _NavItem(icon: Icons.store, label: 'রিটেইলার'),
      const _NavItem(icon: Icons.account_balance_wallet, label: 'বাকি'),
      if (!isRetailer)
        const _NavItem(icon: Icons.upload, label: 'Import'),
      if (!isRetailer)
        const _NavItem(icon: Icons.download, label: 'Export'),
      if (!isRetailer)
        const _NavItem(icon: Icons.backup, label: 'ব্যাকআপ'),
      const _NavItem(icon: Icons.settings, label: 'সেটিংস'),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Firoza PriceBook'),
        actions: [
          IconButton(
            icon: _bellIcon(unread),
            tooltip: 'নোটিফিকেশন',
            onPressed: () => setState(() => _index = _notifIndex),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'রিফ্রেশ',
            onPressed: () => provider.refresh(),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'লগআউট',
            onPressed: () => provider.signOut(),
          ),
        ],
      ),
      body: Column(
        children: [
          if (provider.isOffline)
            Container(
              width: double.infinity,
              color: Colors.orange.shade100,
              padding: const EdgeInsets.all(8),
              child: const Text(
                'অফলাইন — ক্যাশ করা দাম দেখানো হচ্ছে',
                textAlign: TextAlign.center,
              ),
            ),
          Expanded(child: pages[_index.clamp(0, pages.length - 1)]),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(
              top: BorderSide(color: Theme.of(context).dividerColor)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                InkWell(
                  onTap: () => setState(() => _index = i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: _index == i
                              ? Theme.of(context).colorScheme.primary
                              : Colors.transparent,
                          width: 3,
                        ),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Badge(
                          label: Text('${items[i].badge}'),
                          isLabelVisible: items[i].badge > 0,
                          child: Icon(
                            items[i].icon,
                            color: _index == i
                                ? Theme.of(context).colorScheme.primary
                                : null,
                          ),
                        ),
                        Text(
                          items[i].label,
                          style: TextStyle(
                            fontSize: 11,
                            color: _index == i
                                ? Theme.of(context).colorScheme.primary
                                : null,
                            fontWeight: _index == i
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      floatingActionButton: _index == 1 && provider.canEdit
          ? FloatingActionButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const ModelEditorScreen()),
              ),
              tooltip: 'নতুন মডেল',
              child: const Icon(Icons.add),
            )
          : null,
    );
  }
}

/// One tab of the scrollable bottom bar.
class _NavItem {
  final IconData icon;
  final String label;
  final int badge;
  const _NavItem({required this.icon, required this.label, this.badge = 0});
}
