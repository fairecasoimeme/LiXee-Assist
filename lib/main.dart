import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'dart:io';
import 'dart:convert';
import 'screens/wifi_provision_screen.dart';
import 'screens/home_screen.dart';
import 'services/session_manager.dart';
import 'services/session_pool.dart';
import 'services/push_backend.dart';
import 'services/push_register_service.dart';
import 'services/box_client.dart';
import 'services/widget_data_service.dart';
import 'services/action_group_service.dart';
import 'services/device_control_service.dart';
import 'services/thermostat_service.dart';
import 'services/home_widget_bridge.dart';
import 'package:home_widget/home_widget.dart';
import 'tv/tv_home_screen.dart';
import 'panel/app_mode.dart';
import 'services/trusted_roots.dart';
import 'panel/panel_backlight.dart';
import 'panel/panel_home.dart';
import 'panel/panel_mode.dart';
import 'tv/tv_theme.dart' show tvTheme;

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin = FlutterLocalNotificationsPlugin();

const String deviceCheckTaskName = 'com.lixee.assist.deviceCheck';

/// Détection TV unifiée (singleton) — initialisé une seule fois dans main().
class TVDetector {
  static bool _isTV = false;
  static bool get isTV => _isTV;

  static Future<void> init() async {
    // --dart-define=FORCE_TV=true : essayer l'interface TV sur un téléphone.
    if (const bool.fromEnvironment('FORCE_TV')) {
      _isTV = true;
      return;
    }
    if (Platform.isAndroid) {
      try {
        final info = await DeviceInfoPlugin().androidInfo;
        _isTV = info.systemFeatures.contains('android.software.leanback');
      } catch (_) {}
    }
  }
}

/// Relève les métriques Linky de chaque box et les persiste pour le widget.
///
/// Volontairement séparé de [checkDeviceStatusBackground] : les deux tâches
/// sont indépendantes, l'échec de l'une ne doit pas priver l'autre de son tour.
/// [closeSessions] ne doit être vrai que depuis un isolate qui se termine :
/// au premier plan, les sessions sont partagées avec l'écran d'accueil.
/// [only] restreint le relevé à une box, pour l'appui sur un widget.
Future<void> refreshWidgetMetrics({
  bool closeSessions = false,
  String? only,
}) async {
  try {
    await SessionPool.loadPersisted();

    // Publier la liste d'abord : l'utilisateur peut poser un widget et le
    // configurer avant qu'un seul relevé ait abouti.
    await HomeWidgetBridge.publishDeviceList(
      await WidgetDataService.savedDeviceNames(),
    );

    final result = await WidgetDataService.refreshAll(
      mdnsResolver: resolveMdnsIP,
      only: only,
      // Publier box par box, pas en fin de balayage : le processus
      // d'arrière-plan est tué au bout de quelques secondes sous pression
      // mémoire, et une box injoignable coûte jusqu'à dix secondes d'attente.
      // Attendre la fin, c'est risquer de ne rien publier du tout.
      onResult: (name, snapshot) async {
        if (snapshot != null) {
          await HomeWidgetBridge.push(snapshot);
        } else {
          await HomeWidgetBridge.pushFailure(name);
        }
      },
    );
    print('[WIDGET-DATA] ${result.snapshots.length} relevé(s) mis à jour'
        '${result.unreachable.isEmpty ? '' : ', injoignables: ${result.unreachable.join(', ')}'}');
  } finally {
    if (closeSessions) WidgetDataService.disposeAll();
  }
}

/// Relève les appareils Zigbee appairés et les publie pour leurs widgets.
///
/// [only] restreint le relevé à un appareil, désigné par sa clé
/// `box/IEEE` : sur un appui, c'est le seul qui intéresse l'utilisateur.
Future<void> refreshDeviceMetrics({
  bool closeSessions = false,
  String? only,
  bool forceRead = false,
}) async {
  try {
    await SessionPool.loadPersisted();
    final catalogue = <DeviceSnapshot>[];
    final refreshed = <String>{};
    for (final box in await DeviceControlService.savedBoxes()) {
      if (only != null && !only.startsWith('${box.name}/')) continue;

      final devices = await DeviceControlService.fetchAll(
        box,
        mdnsResolver: resolveMdnsIP,
      );
      if (devices.isEmpty) {
        // Une box muette n'a pas « zéro appareil » : on ne touche pas à son
        // catalogue, et seul le widget qui attendait une réponse le signale.
        if (only != null) await HomeWidgetBridge.pushDeviceFailure(only);
        continue;
      }
      refreshed.add(box.name);
      catalogue.addAll(devices);

      // Après une action, la box sert encore la dernière valeur *rapportée*.
      // Sans ce rappel, un volet en mouvement affiche sa position de départ.
      if (forceRead) {
        for (final device in devices.where((d) => d.key == only)) {
          for (final reading in device.readings) {
            await DeviceControlService.forceRead(
              box,
              device,
              reading,
              mdnsResolver: resolveMdnsIP,
            );
          }
        }
      }
      for (final device in devices) {
        if (only == null || device.key == only) {
          await HomeWidgetBridge.pushDevice(device);
        }
      }
    }

    await HomeWidgetBridge.publishDeviceCatalog(catalogue, refreshed);
    print('[DEVICES] ${catalogue.length} appareil(s) relevé(s)');
  } finally {
    if (closeSessions) WidgetDataService.disposeAll();
  }
}

/// Relève les groupes d'actions de chaque box et les publie pour les widgets.
Future<void> refreshActionGroups({bool closeSessions = false}) async {
  try {
    await SessionPool.loadPersisted();
    final catalogue = <ActionGroup>[];
    final refreshed = <String>{};

    for (final box in await DeviceControlService.savedBoxes()) {
      final groups = await ActionGroupService.fetchAll(
        box,
        mdnsResolver: resolveMdnsIP,
      );
      // Une box muette et une box sans groupe se ressemblent : dans le doute
      // on ne touche pas à son catalogue.
      if (groups.isEmpty) continue;
      refreshed.add(box.name);
      catalogue.addAll(groups);
      for (final group in groups) {
        await HomeWidgetBridge.pushGroup(group);
      }
    }

    await HomeWidgetBridge.publishGroupCatalog(catalogue, refreshed);
    print('[GROUPES] ${catalogue.length} groupe(s) relevé(s)');
  } finally {
    if (closeSessions) WidgetDataService.disposeAll();
  }
}

/// Relève les thermostats virtuels de chaque box.
///
/// [onlyBox] restreint le relevé à une box ; le catalogue des autres est
/// conservé tel quel.
Future<void> refreshThermostats({
  bool closeSessions = false,
  String? onlyBox,
}) async {
  try {
    await SessionPool.loadPersisted();
    final catalogue = <ThermostatZone>[];
    final refreshed = <String>{};

    for (final box in await DeviceControlService.savedBoxes()) {
      if (onlyBox != null && box.name != onlyBox) continue;
      final zones = await ThermostatService.fetchAll(
        box,
        mdnsResolver: resolveMdnsIP,
      );
      if (zones.isEmpty) continue;
      refreshed.add(box.name);
      catalogue.addAll(zones);
      for (final zone in zones) {
        await HomeWidgetBridge.pushThermostat(zone);
      }
    }

    await HomeWidgetBridge.publishThermostatCatalog(catalogue, refreshed);
    print('[THERMO] ${catalogue.length} zone(s) relevée(s)');
  } finally {
    if (closeSessions) WidgetDataService.disposeAll();
  }
}

/// Applique une commande de thermostat venue d'un widget.
Future<void> _runThermostatCommand(Uri uri) async {
  await SessionPool.loadPersisted();
  final key = uri.pathSegments.first;
  final boxName = key.split('~').first;
  final zoneName = key.substring(boxName.length + 1);

  final boxes = await DeviceControlService.savedBoxes();
  final box = boxes.where((b) => b.name == boxName).firstOrNull;
  if (box == null) {
    print('[THERMO] Box inconnue: $boxName');
    await HomeWidgetBridge.pushThermostatFailure(key);
    return;
  }

  final q = uri.queryParameters;
  final ok = await ThermostatService.command(
    box,
    zoneName,
    delta: double.tryParse(q['d'] ?? ''),
    forceMode: int.tryParse(q['f'] ?? ''),
    heat: q['h'] == null ? null : q['h'] == '1',
    toggleFrost: q['g'] == '1',
    mdnsResolver: resolveMdnsIP,
  );
  if (!ok) {
    await HomeWidgetBridge.pushThermostatFailure(key);
    return;
  }

  // La box régule en continu : relire tout de suite donnerait la consigne
  // d'avant. Un court délai suffit, l'actionneur n'est pas dans la boucle.
  await Future<void>.delayed(const Duration(seconds: 2));
  // Seule la box commandée a changé : interroger les autres ferait attendre
  // le widget sur chaque box injoignable.
  await refreshThermostats(onlyBox: boxName);
}

/// Déclenche un groupe d'actions depuis son widget.
Future<void> _runActionGroup(String groupKey) async {
  await SessionPool.loadPersisted();
  final boxName = groupKey.split('#').first;
  final groupName = groupKey.substring(boxName.length + 1);

  final boxes = await DeviceControlService.savedBoxes();
  final box = boxes.where((b) => b.name == boxName).firstOrNull;
  if (box == null) {
    print('[GROUPES] Box inconnue: $boxName');
    await HomeWidgetBridge.pushGroupFailure(groupKey);
    return;
  }

  final result = await ActionGroupService.run(
    box,
    groupName,
    mdnsResolver: resolveMdnsIP,
  );
  if (result.ok) {
    print('[GROUPES] $groupName: ${result.sent} action(s) envoyée(s)');
    await HomeWidgetBridge.pushGroupResult(groupKey, result.sent);
  } else {
    print('[GROUPES] $groupName échoué: ${result.error}');
    await HomeWidgetBridge.pushGroupFailure(groupKey);
  }
}

/// Envoie une action sur un appareil, puis relit son état.
///
/// La box se contente d'empiler la trame Zigbee : elle répond avant que
/// l'appareil ait bougé. On relit donc après coup — et plusieurs fois, car un
/// volet met une vingtaine de secondes à arriver et ne rapporte sa position
/// qu'à intervalles grossiers.
Future<void> _runDeviceAction(Uri uri) async {
  final deviceKey = uri.pathSegments[0];
  final actionName = uri.pathSegments[1];
  final boxName = deviceKey.split('/').first;

  await SessionPool.loadPersisted();
  final boxes = await DeviceControlService.savedBoxes();
  final box = boxes.where((b) => b.name == boxName).firstOrNull;
  if (box == null) {
    print('[DEVICES] Box inconnue: $boxName');
    return;
  }

  // Tout ce qu'il faut pour émettre la commande était déjà affiché : le widget
  // le renvoie dans l'URI. Relire l'inventaire de la box d'abord coûtait
  // plusieurs secondes avant que le volet ne bouge.
  final device = DeviceControlService.stub(
    boxName: boxName,
    key: deviceKey,
    shortAddr: int.tryParse(uri.queryParameters['sa'] ?? '') ?? 0,
    endpoint: int.tryParse(uri.queryParameters['e'] ?? '') ?? 1,
  );
  final action = DeviceAction(
    name: actionName,
    command: int.tryParse(uri.queryParameters['c'] ?? '') ?? 0,
    endpoint: device.endpoint,
    value: int.tryParse(uri.queryParameters['v'] ?? '') ?? 0,
    cluster: int.tryParse(uri.queryParameters['cl'] ?? ''),
    manufacturerCode: int.tryParse(uri.queryParameters['m'] ?? ''),
  );
  if (device.shortAddr == 0 || action.command == 0) {
    print('[DEVICES] Commande incomplète: $uri');
    return;
  }
  // Un widget posé avant que le positionnement ne soit retiré des boutons
  // garde les siens jusqu'au prochain rendu : la valeur du gabarit vaut 0, et
  // l'appui fermerait le volet au lieu de demander où l'arrêter.
  if (action.isPosition) {
    print('[DEVICES] Position à choisir, pas depuis un widget: $uri');
    return;
  }

  final sent = await DeviceControlService.send(
    box,
    device,
    action,
    mdnsResolver: resolveMdnsIP,
  );
  if (!sent) {
    await HomeWidgetBridge.pushDeviceFailure(deviceKey);
    return;
  }

  // Relectures espacées : la première attrape les mouvements courts, la
  // dernière la position d'arrivée. S'arrêter à la première afficherait la
  // valeur d'avant l'appui, ce qui ressemblerait à une commande sans effet.
  // La troisième, à 30 s, couvre la course complète d'un volet.
  for (final delay in const [
    Duration(seconds: 4),
    Duration(seconds: 12),
    Duration(seconds: 14),
  ]) {
    await Future<void>.delayed(delay);
    await refreshDeviceMetrics(only: deviceKey, forceRead: true);
  }
}

/// Appui sur un widget : relève et redessine, sans ouvrir l'app.
///
/// Doit être top-level et annoté `vm:entry-point` : l'appel arrive dans un
/// isolate neuf, lancé par le receveur du plugin, où rien de l'app ne tourne.
///
/// C'est le seul rafraîchissement qui échappe aux limites de fréquence
/// d'Android, puisque c'est l'utilisateur qui le demande.
@pragma('vm:entry-point')
Future<void> widgetInteractionCallback(Uri? uri) async {
  if (uri == null) return;
  final watch = Stopwatch()..start();
  TrustedRoots.install();
  await HomeWidgetBridge.init();
  print('[WIDGET-DATA] Appui widget ($uri)');

  try {
    switch (uri.host) {
      case 'refresh':
        // L'URI porte la box du widget touché. Balayer les autres n'apporterait
        // rien à l'écran et ferait durer l'attente de plusieurs secondes par
        // box muette — assez pour que le système tue le processus avant la fin.
        final device =
            uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
        try {
          await refreshWidgetMetrics(only: device);
        } catch (e) {
          print('[WIDGET-DATA] Relevé sur appui échoué: $e');
          if (device != null) await HomeWidgetBridge.pushFailure(device);
        }

      case 'devrefresh':
        final key = uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
        await refreshDeviceMetrics(only: key);

      case 'devaction':
        if (uri.pathSegments.length < 2) return;
        await _runDeviceAction(uri);

      case 'groupaction':
        if (uri.pathSegments.isEmpty) return;
        await _runActionGroup(uri.pathSegments.first);

      case 'grouprefresh':
        await refreshActionGroups();

      case 'thermo':
        if (uri.pathSegments.isEmpty) return;
        await _runThermostatCommand(uri);

      case 'thermorefresh':
        // La clé vaut « box~zone » : seule la box du widget est relevée.
        final key = uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
        await refreshThermostats(onlyBox: key?.split('~').first);
    }
  } finally {
    // Les sessions restent ouvertes : le moteur survit quelques minutes à
    // l'appui (WidgetRefreshWorker), et l'appui suivant repart de la même
    // connexion, sans login ni poignée de main TLS. Les fermer ici couperait
    // aussi un relevé encore en vol sur ce même isolate.
    print('[WIDGET] Appui ${uri.host} ${watch.elapsedMilliseconds} ms');
  }
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    TrustedRoots.install();
    await HomeWidgetBridge.init();
    try {
      await checkDeviceStatusBackground();
    } catch (e) {
      // Silently handle errors to avoid crashing the worker
    }
    try {
      // Isolate éphémère : refermer les sessions HTTP en sortant.
      await refreshWidgetMetrics();
    } catch (e) {
      print('[WIDGET-DATA] Relevé échoué dans le worker: $e');
    }
    try {
      await refreshDeviceMetrics();
    } catch (e) {
      print('[DEVICES] Relevé échoué dans le worker: $e');
    }
    try {
      await refreshActionGroups();
    } catch (e) {
      print('[GROUPES] Relevé échoué dans le worker: $e');
    }
    try {
      await refreshThermostats(closeSessions: true);
    } catch (e) {
      print('[THERMO] Relevé échoué dans le worker: $e');
    }
    return Future.value(true);
  });
}

bool _widgetRefreshRunning = false;
bool _widgetRefreshQueued = false;

/// Relève tout ce qui alimente les widgets : Linky, appareils, groupes
/// d'actions, thermostats.
///
/// Un appel pendant un relevé en cours n'en lance pas un second en
/// parallèle : il en demande un nouveau à la suite.
Future<void> refreshAllWidgetData() async {
  if (_widgetRefreshRunning) {
    _widgetRefreshQueued = true;
    return;
  }
  _widgetRefreshRunning = true;
  try {
    do {
      _widgetRefreshQueued = false;
      try {
        await refreshWidgetMetrics();
      } catch (e) {
        print('[WIDGET-DATA] Relevé échoué: $e');
      }
      // Après le Linky : c'est le relevé des appareils qui alimente le
      // catalogue de l'écran de configuration, sans lequel aucun widget
      // d'appareil ne peut être posé.
      try {
        await refreshDeviceMetrics();
      } catch (e) {
        print('[DEVICES] Relevé échoué: $e');
      }
      try {
        await refreshActionGroups();
      } catch (e) {
        print('[GROUPES] Relevé échoué: $e');
      }
      try {
        await refreshThermostats();
      } catch (e) {
        print('[THERMO] Relevé échoué: $e');
      }
    } while (_widgetRefreshQueued);
  } finally {
    _widgetRefreshRunning = false;
  }
}

/// À appeler dès qu'une box est ajoutée, modifiée ou retirée : sa liste est
/// republiée pour les widgets, puis ses données sont relevées.
void boxListChanged() {
  () async {
    try {
      await HomeWidgetBridge.publishSavedBoxes();
    } catch (e) {
      print('[WIDGET-DATA] Liste des box non publiée: $e');
    }
    await refreshAllWidgetData();
  }();
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Avant toute connexion : le tunnel doit être joignable même d'un
  // Android qui ne connaît pas les racines Let's Encrypt récentes.
  TrustedRoots.install();

  // Avant tout appel réseau : un widget posé dès le lancement doit déjà
  // pouvoir proposer les box.
  try {
    await HomeWidgetBridge.publishSavedBoxes();
  } catch (e) {
    print('[WIDGET-DATA] Liste des box non publiée: $e');
  }

  // Notifications push : Firebase, et la permission de les afficher
  await PushBackend.init();

  // Récupérer le token FCM et l'enregistrer sur remote.lixee-box.fr
  try {
    final fcmToken = await PushBackend.token();
    print('[FCM] Token ${fcmToken == null ? 'absent' : 'reçu'}');

    // Enregistrer le token FCM pour tous les devices avec credentials tunnel
    if (fcmToken != null) {
      // Lancer en background sans bloquer le démarrage de l'UI
      () async {
        await PushRegisterService.registerFcmTokenForAllDevices(fcmToken: fcmToken);
      }();
    }
  } catch (e) {
    print('[FCM] Token unavailable (pas de Play Services ?): $e');
  }

  // Rend la jauge du widget cliquable : l'appui réveille un isolate qui
  // exécute widgetInteractionCallback.
  await HomeWidgetBridge.init();
  await HomeWidget.registerInteractivityCallback(widgetInteractionCallback);

  // Premier relevé au démarrage, sans bloquer l'UI : le widget dispose d'une
  // valeur fraîche sans attendre le prochain tour du worker (15 min).
  refreshAllWidgetData();

  // Jeton renouvelé → ré-enregistrement ; message au premier plan → affiché
  PushBackend.listen(
    onTokenRefresh: PushRegisterService.forceReRegister,
    onMessage: (id, title, body) {
      if (title == null && body == null) return;
      flutterLocalNotificationsPlugin.show(
        id,
        title ?? 'LiXee-Box',
        body ?? '',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'fcm_channel',
            'Notifications Push',
            importance: Importance.high,
            priority: Priority.high,
            icon: '@drawable/ic_stat_notify',
            color: Color(0xFF2196F3),
          ),
        ),
      );
    },
  );

  // Initialiser WorkManager
  await Workmanager().initialize(callbackDispatcher);

  // Enregistrer la tâche périodique (minimum 15 minutes sur Android)
  await Workmanager().registerPeriodicTask(
    deviceCheckTaskName,
    deviceCheckTaskName,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(
      networkType: NetworkType.connected,
    ),
    existingWorkPolicy: ExistingWorkPolicy.replace,
  );

  if (Platform.isAndroid) {
    final androidInfo = await DeviceInfoPlugin().androidInfo;
    if (androidInfo.version.sdkInt >= 33) {
      await Permission.notification.request();
    }
  }

  const androidInit = AndroidInitializationSettings('@drawable/ic_stat_notify');
  const iosInit = DarwinInitializationSettings();

  const initSettings = InitializationSettings(
    android: androidInit,
    iOS: iosInit,
  );

  await flutterLocalNotificationsPlugin.initialize(initSettings);

  // Initialisation WebView avec debugging uniquement en mode debug
  if (Platform.isAndroid && kDebugMode) {
    await InAppWebViewController.setWebContentsDebuggingEnabled(true);
  }

  // Demande les permissions réseau et localisation
  await Permission.location.request();

  // Détecter si l'appareil est une Android TV (une seule fois)
  await TVDetector.init();
  // Un panneau mural n'est pas une TV : le kiosque tactile lui est réservé.
  if (!TVDetector.isTV) await PanelDetector.init();
  if (PanelDetector.isPanel) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await PanelBacklight.init();
  }
  await AppMode.init(panel: PanelDetector.isPanel, tv: TVDetector.isTV);

  runApp(MyApp());
}

Future<void> checkDeviceStatusBackground() async {
  // Initialiser les notifications dans le worker (contexte isolé)
  final notifPlugin = FlutterLocalNotificationsPlugin();
  const androidInit = AndroidInitializationSettings('@drawable/ic_stat_notify');
  const initSettings = InitializationSettings(android: androidInit);
  await notifPlugin.initialize(initSettings);

  SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  List<String> rawDevices = prefs.getStringList('saved_devices') ?? [];

  List<String> validDevices = [];

  for (var entry in rawDevices) {
    List<String> parts = entry.split('|');
    // Formats supportés : 2, 3 (fallback sans auth), 5 (auth), 6 (auth+fallback)
    if (parts.length == 2 ||
        (parts.length == 3 && parts[2] != 'auth') ||
        (parts.length == 5 && parts[2] == 'auth') ||
        (parts.length == 6 && parts[2] == 'auth')) {
      validDevices.add(entry);
    }
  }

  for (var entry in validDevices) {
    List<String> parts = entry.split('|');
    String deviceName = parts[0];
    String? login;
    String? password;

    // Extraire login/password selon le format
    if ((parts.length == 5 || parts.length == 6) && parts[2] == 'auth') {
      login = parts[3];
      password = parts[4];
    }

    // Construire la liste d'URLs à essayer (primaire + fallback)
    List<String> urlsToTry = [parts[1]];
    if (parts.length == 3 && parts[2] != 'auth') {
      urlsToTry.add(parts[2]); // fallback sans auth
    } else if (parts.length == 6 && parts[2] == 'auth') {
      urlsToTry.add(parts[5]); // fallback avec auth
    }

    // Essayer chaque URL jusqu'à en trouver une qui répond
    String? deviceUrl;
    for (final candidate in urlsToTry) {
      String resolvedUrl = candidate;
      if (!resolvedUrl.startsWith('http')) {
        resolvedUrl = "http://$resolvedUrl";
      }

      if (isIPAddress(candidate) || isDNSName(candidate)) {
        // IP ou DNS : utiliser directement
        deviceUrl = resolvedUrl;
      } else {
        // mDNS (.local) : résolution nécessaire
        // Par l'adresse : le nom de la box n'est qu'un libellé.
        String? ip = await resolveMdnsIP(
          BoxClient.mdnsName(candidate) ?? deviceName,
        );
        if (ip != null) {
          deviceUrl = "http://$ip";
        }
      }

      if (deviceUrl != null) {
        // Tester si cette URL répond
        final dio = Dio();
        dio.options.connectTimeout = const Duration(seconds: 5);
        try {
          await dio.get(
            "$deviceUrl/poll",
            options: Options(
              sendTimeout: const Duration(seconds: 2),
              receiveTimeout: const Duration(seconds: 3),
              validateStatus: (status) => true,
            ),
          );
          break; // URL joignable, on la garde
        } catch (_) {
          print('[BG] $deviceUrl injoignable, essai suivant...');
          deviceUrl = null; // Pas joignable, essayer la suivante
        } finally {
          dio.close(force: true);
        }
      }
    }

    if (deviceUrl == null) continue; // Aucune URL joignable

    try {
      int statusCode;
      String responseBody;

      if (login != null && password != null) {
        // Détecter le mode auth
        final authMode = await detectAuthMode(deviceUrl);

        if (authMode == AuthMode.form) {
          final session = SessionManager(
            targetBaseUrl: deviceUrl,
            username: login,
            password: password,
          );
          try {
            final result = await session.authenticatedGet('/poll');
            statusCode = result.statusCode;
            responseBody = result.body;
          } finally {
            session.close();
          }
        } else {
          final dio = Dio();
          dio.options.connectTimeout = const Duration(seconds: 5);
          try {
            final response = await dio.get(
              "$deviceUrl/poll",
              options: Options(
                sendTimeout: const Duration(seconds: 2),
                receiveTimeout: const Duration(seconds: 5),
                responseType: ResponseType.plain,
                headers: {
                  'Authorization': 'Basic ${base64Encode(utf8.encode('$login:$password'))}',
                },
              ),
            );
            statusCode = response.statusCode ?? 0;
            responseBody = response.data?.toString() ?? '';
          } finally {
            dio.close(force: true);
          }
        }
      } else {
        final dio = Dio();
        dio.options.connectTimeout = const Duration(seconds: 5);
        try {
          final response = await dio.get(
            "$deviceUrl/poll",
            options: Options(
              sendTimeout: const Duration(seconds: 2),
              receiveTimeout: const Duration(seconds: 5),
              responseType: ResponseType.plain,
            ),
          );
          statusCode = response.statusCode ?? 0;
          responseBody = response.data?.toString() ?? '';
        } finally {
          dio.close(force: true);
        }
      }

      if (statusCode == 200 && responseBody.isNotEmpty) {
        int notifId = 0;
        final jsonData = jsonDecode(responseBody);
        if (jsonData != null && jsonData['notifications'] != null) {
          List<dynamic> notifications = jsonData['notifications'];

          for (var notif in notifications) {
            var title = "";
            if (notif['type'] == 1) {
              title = "❌ $deviceName - ${notif['title']}";
            }
            if (notif['type'] == 2) {
              title = "⚠️ $deviceName - ${notif['title']}";
            } else if (notif['type'] == 3) {
              title = "️📋 $deviceName - ${notif['title']}";
            }
            await saveNotification(deviceName, notif['timeStamp'], title, notif['message']);
            await notifPlugin.show(
              notifId++,
              title,
              notif['message'] ?? '',
              NotificationDetails(
                android: AndroidNotificationDetails(
                  'lixee_channel_id',
                  'Lixee Notifications',
                  importance: Importance.defaultImportance,
                  priority: Priority.defaultPriority,
                  styleInformation: BigTextStyleInformation(
                    notif['message'] ?? '',
                    summaryText: 'Voir plus',
                  ),
                ),
              ),
            );
          }
        }
      }
    } catch (e) {
      // Silently handle errors
    }
  }
}

// ✅ Définition de `MyApp`
class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Le passage d'un mode à l'autre reconstruit toute l'application : le
    // thème, l'échelle et la pile d'écrans changent ensemble.
    return ValueListenableBuilder<bool>(
      valueListenable: AppMode.kiosk,
      builder: (context, kiosk, _) => _app(kiosk),
    );
  }

  Widget _app(bool kiosk) {
    const lixeeBlue = Color(0xFF1B75BC);
    return MaterialApp(
      key: ValueKey(kiosk),
      debugShowCheckedModeBanner: false,
      title: 'LiXee-Assist',
      builder:
          kiosk
              ? (context, child) =>
                  PanelWake(child: PanelScale(child: child!))
              : null,
      theme: TVDetector.isTV || kiosk ? tvTheme() : ThemeData(
        primarySwatch: Colors.blue,
        focusColor: lixeeBlue.withOpacity(0.2),
        hoverColor: lixeeBlue.withOpacity(0.1),
        // Style de focus global pour les boutons (visible au D-pad TV)
        iconButtonTheme: IconButtonThemeData(
          style: ButtonStyle(
            overlayColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return lixeeBlue.withOpacity(0.25);
              }
              return null;
            }),
            side: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return const BorderSide(color: lixeeBlue, width: 2);
              }
              return null;
            }),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: ButtonStyle(
            overlayColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return lixeeBlue.withOpacity(0.15);
              }
              return null;
            }),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: ButtonStyle(
            overlayColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return lixeeBlue.withOpacity(0.15);
              }
              return null;
            }),
            side: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return const BorderSide(color: lixeeBlue, width: 2);
              }
              return const BorderSide(color: lixeeBlue);
            }),
          ),
        ),
      ),
      home:
          TVDetector.isTV
              ? const TvHomeScreen()
              : kiosk
              ? const PanelHomeScreen()
              : HomeScreen(),
    );
  }
}

class ZigPowerApp extends StatelessWidget {
  final GoRouter _router = GoRouter(
    routes: [
      GoRoute(path: '/wifi_provision',builder: (context, state) => WifiProvisionScreen()),
    ],
  );

  ZigPowerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      routerConfig: _router,
      debugShowCheckedModeBanner: false,
    );
  }
}
