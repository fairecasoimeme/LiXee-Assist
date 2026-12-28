import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zigpower_connect/services/widget_data_service.dart';

/// Une box à deux Linky, l'un de consommation, l'autre de production, dont
/// une route peut tomber en panne.
class _FakeBox {
  final HttpServer server;
  final broken = <String>{};
  var exports = 0;

  _FakeBox._(this.server) {
    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      if (path == '/exportEnergyChart') exports++;
      if (broken.contains(path)) {
        // En retard : le reste a le temps d'arriver.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        response.statusCode = 500;
      } else {
        response.write(switch (path) {
          '/getLinky' => '{"PAPP": 1000}',
          '/getDevices' =>
            '{"c": {"INFO": {"model": "ZLinky_TIC"}, "FF66": {"0": "BASE"}},'
                '"p": {"INFO": {"model": "ZLinky_TIC"},'
                '"FF66": {"0": "PRODUCTEUR"}}}',
          '/getDevice' => '{"FF66": {"519": "014F"}}',
          '/exportEnergyChart' =>
            'Heure;Consommation totale (Wh)\n14H;500\n15H;600\n',
          _ => '',
        });
      }
      await response.close();
    });
  }

  static Future<_FakeBox> start() async =>
      _FakeBox._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  String get entry => 'box|http://127.0.0.1:${server.port}';
}

void main() {
  late _FakeBox box;

  setUp(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    box = await _FakeBox.start();
  });
  tearDown(() => box.server.close(force: true));

  Future<LinkySnapshot?> read() => WidgetDataService.fetchForDevice(box.entry);

  test('un second relevé dans les dix minutes garde l\'historique', () async {
    expect((await read())!.hourly, hasLength(2));
    // Le kiosque passe juste après la mise à jour des widgets.
    expect((await read())!.hourly, hasLength(2));
    expect(box.exports, 1, reason: 'pas de second téléchargement');
  });

  test('l\'historique survit à une panne du relevé', () async {
    box.broken.add('/getLinky');
    expect(await read(), isNull);
    box.broken.clear();
    expect((await read())!.hourly, hasLength(2));
  });

  test('un export en panne est redemandé au relevé suivant', () async {
    box.broken.add('/exportEnergyChart');
    expect((await read())!.hourly, isEmpty);
    box.broken.clear();
    final next = (await read())!;
    expect(next.hourly, hasLength(2));
    expect(next.productionPowerVA, 335);
  });

  test('l\'historique survit à une coupure de la production', () async {
    // Une réponse coupée lève une exception, là où un 500 rend « rien ».
    final cut = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => cut.close(force: true));
    var down = true;
    cut.listen((request) async {
      if (request.uri.path == '/getDevice' && down) {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.destroy();
        return;
      }
      final upstream = await (await HttpClient().getUrl(
        Uri.parse('http://127.0.0.1:${box.server.port}${request.uri}'),
      )).close();
      await upstream.pipe(request.response);
    });
    Future<LinkySnapshot?> through() =>
        WidgetDataService.fetchForDevice('coupe|http://127.0.0.1:${cut.port}');

    final first = (await through())!;
    expect(first.hourly, hasLength(2));
    expect(first.productionPowerVA, isNull);
    down = false;
    final second = (await through())!;
    expect(second.hourly, hasLength(2));
    expect(second.productionPowerVA, 335);
  });
}
