import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zigpower_connect/services/box_client.dart';
import 'package:zigpower_connect/services/box_rename.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('adresse en .local', () {
    test('le hostname vient de l\'adresse, avec ou sans schéma', () {
      expect(BoxClient.mdnsName('http://lixeebox-8bf0.local'), 'lixeebox-8bf0');
      expect(BoxClient.mdnsName('lixeebox-8bf0.local/'), 'lixeebox-8bf0');
      expect(BoxClient.mdnsName('http://192.168.1.2'), isNull);
      expect(BoxClient.mdnsName('https://abc.lixee-box.fr'), isNull);
    });

    test('une box renommée est cherchée par son hostname', () async {
      SharedPreferences.setMockInitialValues({});
      final device = BoxDevice.tryParse('Maison|http://lixeebox-8bf0.local')!;
      final asked = <String>[];
      final routes =
          await BoxClient.routes(
            device,
            mdnsResolver: (host) async {
              asked.add(host);
              return '192.168.1.2';
            },
          ).toList();
      expect(asked, ['lixeebox-8bf0']);
      expect(routes.single.$2.baseUrl, 'http://192.168.1.2');
    });
  });

  group('renommage', () {
    test('notifications, relevés et kiosque suivent', () async {
      SharedPreferences.setMockInitialValues({
        'saved_devices': ['Maison|http://lixeebox-8bf0.local'],
        'notifications_LIXEEBOX-8BF0': ['1|a|b'],
        'widget_snapshot_LIXEEBOX-8BF0': jsonEncode({
          'deviceName': 'LIXEEBOX-8BF0',
          'ts': 1,
        }),
        'energy_extras_LIXEEBOX-8BF0': '{}',
        'power_peaks_LIXEEBOX-8BF0': '{"2026-11-01":10}',
        'panel_box': 'LIXEEBOX-8BF0',
      });
      await BoxRename.move('LIXEEBOX-8BF0', 'Maison');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('notifications_Maison'), ['1|a|b']);
      expect(prefs.getString('power_peaks_Maison'), '{"2026-11-01":10}');
      expect(prefs.getString('energy_extras_Maison'), '{}');
      expect(jsonDecode(prefs.getString('widget_snapshot_Maison')!), {
        'deviceName': 'Maison',
        'ts': 1,
      });
      expect(prefs.getString('panel_box'), 'Maison');
      expect(prefs.containsKey('notifications_LIXEEBOX-8BF0'), isFalse);
    });

    test('une autre box de ce nom garde ses données', () async {
      SharedPreferences.setMockInitialValues({
        'saved_devices': ['Maison|http://a.local', 'box|http://b.local'],
        'notifications_box': ['1|a|b'],
      });
      await BoxRename.move('box', 'Maison');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('notifications_box'), ['1|a|b']);
      expect(prefs.containsKey('notifications_Maison'), isFalse);
    });

    test('rien n\'est écrasé sous le nouveau nom', () async {
      SharedPreferences.setMockInitialValues({
        'saved_devices': ['Maison|http://a.local'],
        'notifications_box': ['ancienne'],
        'notifications_Maison': ['déjà là'],
      });
      await BoxRename.move('box', 'Maison');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('notifications_Maison'), ['déjà là']);
    });

    test('le choix des widgets suit, sans toucher aux autres box', () {
      expect(BoxRename.rebind('box', 'box', 'Maison'), 'Maison');
      expect(BoxRename.rebind('box/00158d', 'box', 'Maison'), 'Maison/00158d');
      expect(BoxRename.rebind('box#Soir', 'box', 'Maison'), 'Maison#Soir');
      expect(BoxRename.rebind('box~Salon', 'box', 'Maison'), 'Maison~Salon');
      expect(BoxRename.rebind('box2/00158d', 'box', 'Maison'), isNull);
    });
  });
}
