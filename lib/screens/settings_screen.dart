import 'package:flutter/material.dart';

import '../database/app_database.dart';
import '../database/daos/user_settings_dao.dart';
import '../services/geofence_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _enabled = false;
  String _scope = NotificationScope.today;
  int _radius = 500;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await getDatabase();
    final dao = UserSettingsDao(db);
    final s = await dao.getSettings();
    if (!mounted) return;
    setState(() {
      _enabled = s.notificationsEnabled;
      _scope = s.notificationScope;
      _radius = s.notificationRadiusMeters;
      _loading = false;
    });
  }

  Future<void> _save({bool? enabled, String? scope, int? radius}) async {
    final db = await getDatabase();
    final dao = UserSettingsDao(db);
    await dao.updateSettings(
      notificationsEnabled: enabled,
      notificationScope: scope,
      notificationRadiusMeters: radius,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                SwitchListTile(
                  title: const Text('GPS notifications'),
                  subtitle: const Text(
                      'Get alerted when near a planned attraction'),
                  value: _enabled,
                  onChanged: (v) async {
                    if (v) {
                      final granted =
                          await GeofenceService.requestPermissions();
                      if (!mounted) return;
                      if (!granted) {
                        _save(enabled: false);
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Location permission required for GPS notifications'),
                          ),
                        );
                        return;
                      }
                    }
                    setState(() => _enabled = v);
                    _save(enabled: v);
                  },
                ),
                if (_enabled) ...[
                  const Divider(),
                  ListTile(
                    title: const Text('Notification scope'),
                    trailing: DropdownButton<String>(
                      value: _scope,
                      items: const [
                        DropdownMenuItem(
                          value: NotificationScope.today,
                          child: Text('Today only'),
                        ),
                        DropdownMenuItem(
                          value: NotificationScope.trip,
                          child: Text('Whole active trip'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _scope = v);
                          _save(scope: v);
                        }
                      },
                    ),
                  ),
                  const Divider(),
                  ListTile(
                    title: const Text('Proximity radius'),
                    subtitle:
                        Text('Alert when within $_radius m of an attraction'),
                    trailing: SizedBox(
                      width: 80,
                      child: TextFormField(
                        initialValue: _radius.toString(),
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        decoration: const InputDecoration(
                          suffixText: 'm',
                          isDense: true,
                        ),
                        onFieldSubmitted: (v) {
                          final r = int.tryParse(v);
                          if (r != null && r >= 100 && r <= 2000) {
                            setState(() => _radius = r);
                            _save(radius: r);
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
