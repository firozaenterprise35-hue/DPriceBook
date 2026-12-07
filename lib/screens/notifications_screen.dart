import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/app_notification.dart';
import '../providers/app_provider.dart';
import 'model_detail_screen.dart';

/// Notifications: in-app price-change / scheduled / backup / import
/// alerts. Retailer rows contain RP/MRP only — DP is never in them
/// (the service creates a separate RP-only row for retailers).
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppProvider>().loadNotifications();
    });
  }

  String _date(DateTime? d) =>
      d == null ? '' : DateFormat('dd-MM-yyyy HH:mm').format(d);

  IconData _icon(String type) {
    switch (type) {
      case 'scheduled_applied':
        return Icons.schedule;
      case 'backup':
        return Icons.backup;
      case 'import':
        return Icons.upload_file;
      default:
        return Icons.price_change;
    }
  }

  Future<void> _open(AppNotification n) async {
    final provider = context.read<AppProvider>();
    await provider.markNotificationRead(n.id);
    if (n.modelId == null) return;
    final matches =
        provider.models.where((m) => m.id == n.modelId).toList();
    if (matches.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('মডেলটি এখন আর তালিকায় নেই')));
      }
      return;
    }
    if (mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ModelDetailScreen(model: matches.first)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final list = p.notifications;
    return RefreshIndicator(
      onRefresh: () => p.loadNotifications(),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Text(
                  'নোটিফিকেশন (${p.unreadCount} অপঠিত)',
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                if (p.unreadCount > 0)
                  OutlinedButton(
                    onPressed: () => p.markAllNotificationsRead(),
                    child: const Text('সব পড়া হয়েছে'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('কোনো নোটিফিকেশন নেই'))
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (ctx, i) {
                      final n = list[i];
                      return ListTile(
                        leading: Icon(_icon(n.type),
                            color: n.isRead ? Colors.grey : Colors.green),
                        title: Text(
                          n.title,
                          style: TextStyle(
                              fontWeight: n.isRead
                                  ? FontWeight.normal
                                  : FontWeight.bold),
                        ),
                        subtitle: Text('${n.body}\n${_date(n.createdAt)}'),
                        isThreeLine: true,
                        trailing: n.isRead
                            ? null
                            : const Icon(Icons.circle,
                                size: 10, color: Colors.green),
                        onTap: () => _open(n),
                      );
                    },
                  ),
          ),
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'দাম বদলালে রিটেইলাররা RP / MRP-র খবর পায় — DP কখনো নোটিফিকেশনে থাকে না।',
              style: TextStyle(color: Colors.grey),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
