import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zigpower_connect/panel/panel_views.dart';
import 'package:zigpower_connect/services/box_client.dart';
import 'package:zigpower_connect/services/device_control_service.dart';
import 'package:zigpower_connect/tv/tv_tabs.dart';
import 'package:zigpower_connect/tv/tv_theme.dart';

/// Gabarits de la box v3.6, réduits aux champs utiles.
Map<String, dynamic> _status(
  String name,
  String cluster,
  int attribute, [
  String? unit,
  double coefficient = 1,
]) => {
  'name': name,
  'cluster': cluster,
  'attribut': attribute,
  'visible': 1,
  'coefficient': coefficient,
  if (unit != null) 'unit': unit,
};

Map<String, dynamic> _mode(String name, int value, [String cluster = 'FC00']) =>
    {
      'name': name,
      'command': 400,
      'endpoint': 1,
      'cluster': cluster,
      'manufacturerSpecific': '0x128B',
      'value': value,
    };

final _templates = <String, dynamic>{
  '81.json': {
    'SIN-4-FP-21': [
      {
        'status': [
          _status('On/Off', '0006', 0),
          _status('Consommation', '0702', 0, 'Wh'),
          _status('Puissance', '0702', 1024, 'W'),
          _status('Pilote', 'FC00', 0),
        ],
        'action': [
          _mode('CONFORT', 1),
          _mode('HORS GEL', 3),
          _mode('ARRET', 0),
        ],
      },
    ],
  },
  '1281.json': {
    'SEM-4-1-00': [
      {
        'status': [
          _status('Tension', '0B04', 1285, 'V', 0.01),
          _status('Puissance active', '0B04', 1291, 'W'),
          _status('Energie', '0702', 0, 'Wh'),
        ],
        'action': [],
      },
    ],
  },
  '266.json': {
    'default': [
      {
        'status': [
          _status('On/Off', '0006', 0),
          _status('Choix', 'FC41', 0),
          _status('Tension', '0B04', 1285, 'V'),
          _status('Puissance', '0B04', 1291, 'W'),
        ],
        'action': [_mode('FORCE ON', 1, 'FC41')],
      },
    ],
  },
};

List<DeviceSnapshot> _devices({String mode = '01'}) =>
    DeviceControlService.parseDevices('box', '''
{
  "a": {"INFO": {"shortAddr": "1", "device_id": "81", "model": "SIN-4-FP-21",
        "alias": "Radiateur sous-sol"},
        "0006": {"0": "01"}, "0702": {"0": "10", "1024": "0352"},
        "FC00": {"0": "$mode"}},
  "b": {"INFO": {"shortAddr": "2", "device_id": "1281", "model": "SEM-4-1-00",
        "alias": "Piscine"},
        "0B04": {"1285": "5E88", "1291": "0320"}, "0702": {"0": "10"}},
  "c": {"INFO": {"shortAddr": "3", "device_id": "266", "model": "Prise",
        "alias": "Prise"},
        "0006": {"0": "01"}, "FC41": {"0": "01"},
        "0B04": {"1285": "00F2", "1291": "0C"}}
}''', _templates);

void main() {
  test('fil pilote : le mode au nom de son bouton, puis la puissance', () {
    for (final (hex, name) in [
      ('00', 'Arrêt'),
      ('01', 'Confort'),
      ('03', 'Hors gel'),
    ]) {
      final shown = tvShownReadings(_devices(mode: hex).first);
      expect(shown.first.text, name);
      expect(shown[1].value, 850);
      expect(shown, hasLength(4));
    }
    // Un mode sans bouton : pas de nom inventé.
    final unknown = tvShownReadings(_devices(mode: '09').first);
    expect(unknown.any((r) => r.label == 'Mode'), isFalse);
  });

  test('sous-compteur : la puissance avant la tension', () {
    final shown = tvShownReadings(_devices()[1]);
    expect(shown.first.unit, 'W');
    expect(shown.first.value, 800);
    expect(shown[1].name, 'Tension');
  });

  test('un contacteur ne prend pas le nom d\'un mode', () {
    final shown = tvShownReadings(_devices()[2]);
    expect(shown.first.name, 'On/Off');
    expect(shown.first.text, 'Allumé');
    expect(shown.skip(1).every((r) => r.text == null), isTrue);
  });

  test('une sortie se lit Allumé ou Éteint, avec son repère', () {
    List<DeviceReading> read(String name, String hex) =>
        DeviceControlService.parseDevices(
          'box',
          '{"a": {"INFO": {"device_id": "0", "model": "m"}, '
              '"0006": {"0": "$hex"}}}',
          {
            '0.json': {
              'default': [
                {
                  'status': [_status(name, '0006', 0)],
                },
              ],
            },
          },
        ).first.readings;

    expect(read('On/Off', '00').first.text, 'Éteint');
    expect(tvSpeaksForItself(read('On/Off', '01').first), isTrue);
    final l2 = read('On/Off L2', '01').first;
    expect('${tvReadingName(l2)} ${tvReadingValue(l2)}', 'L2 Allumé');
    expect(tvSpeaksForItself(l2), isFalse);
    // Un contact ou une alarme n'est ni allumé ni éteint.
    expect(read('Contact', '01').first.text, isNull);
    expect(read('On/Off', '02').first.text, isNull);
  });

  testWidgets('tuiles du kiosque', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: tvTheme(),
        home: Scaffold(
          body: PanelDevicesView(
            box: const BoxDevice(name: 'box', primaryUrl: 'http://127.0.0.1'),
            devices: _devices(),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Mode Confort'), findsOneWidget);
    expect(find.text('Puissance 850 W'), findsOneWidget);
    expect(find.text('800 W'), findsOneWidget);
    expect(find.text('Allumé'), findsOneWidget);
    expect(find.text('Puissance 12 W'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
