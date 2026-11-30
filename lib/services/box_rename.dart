import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'box_client.dart';

/// Suit une box qui change de nom dans l'application.
///
/// Le nom n'est qu'un libellé, mais l'application range sous lui les
/// notifications, les relevés et le choix des widgets : sans ce
/// déménagement, une box renommée perdait les siens.
class BoxRename {
  BoxRename._();

  /// Clés « préfixe + nom » des préférences.
  static const _prefixes = [
    'notifications_',
    'widget_snapshot_',
    'energy_extras_',
    'power_peaks_',
  ];

  /// Déplace ce qui est rangé sous [from] vers [to]. À appeler une fois la
  /// liste des box enregistrée.
  static Future<void> move(String from, String to) async {
    if (from == to || from.isEmpty || to.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    // Une autre box porte encore l'ancien nom : ces données sont aussi les
    // siennes.
    final names = (prefs.getStringList('saved_devices') ?? const <String>[])
        .map((e) => BoxDevice.tryParse(e)?.name);
    if (names.contains(from)) return;

    for (final prefix in _prefixes) {
      final value = prefs.get('$prefix$from');
      if (value == null || prefs.containsKey('$prefix$to')) continue;
      if (value is List) {
        await prefs.setStringList('$prefix$to', value.cast<String>());
      } else if (value is String) {
        await prefs.setString(
          '$prefix$to',
          prefix == 'widget_snapshot_' ? _renamed(value, to) : value,
        );
      }
      await prefs.remove('$prefix$from');
    }
    // La box affichée par le kiosque est retenue par son nom.
    if (prefs.getString('panel_box') == from) {
      await prefs.setString('panel_box', to);
    }
    await _moveWidgets(from, to);
  }

  /// Le relevé porte lui-même le nom de sa box.
  static String _renamed(String snapshot, String name) {
    try {
      final json = jsonDecode(snapshot) as Map<String, dynamic>;
      return jsonEncode({...json, 'deviceName': name});
    } catch (_) {
      return snapshot;
    }
  }

  /// Le choix d'un widget : le nom de la box, seul (Linky) ou suivi de
  /// l'appareil (`/`), du groupe (`#`) ou du thermostat (`~`). `null` si ce
  /// n'est pas cette box.
  @visibleForTesting
  static String? rebind(String binding, String from, String to) {
    if (binding == from) return to;
    for (final separator in const ['/', '#', '~']) {
      if (binding.startsWith('$from$separator')) {
        return '$to${binding.substring(from.length)}';
      }
    }
    return null;
  }

  /// Les widgets Android déjà posés. Sur iOS, le choix appartient au
  /// système : le widget est à reconfigurer.
  static Future<void> _moveWidgets(String from, String to) async {
    if (!Platform.isAndroid) return;
    try {
      for (final widget in await HomeWidget.getInstalledWidgets()) {
        final id = widget.androidWidgetId;
        if (id == null) continue;
        for (final kind in const ['widget', 'device', 'group', 'thermo']) {
          final key = '${kind}_binding_$id';
          final binding = await HomeWidget.getWidgetData<String>(key);
          if (binding == null) continue;
          final moved = rebind(binding, from, to);
          if (moved != null) {
            await HomeWidget.saveWidgetData<String>(key, moved);
          }
        }
      }
    } catch (e) {
      print('[RENAME] Widgets non suivis: $e');
    }
  }
}
