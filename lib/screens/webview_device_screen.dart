import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';
import '../services/proxy_server.dart';
import '../main.dart' show TVDetector, boxListChanged;
import '../tv/tv_theme.dart' show isMenuKey, isSelectKey;
import '../tv/tv_web_navigation.dart';

class WebViewDeviceScreen extends StatefulWidget {
  final String deviceEntry;
  final String url;
  final bool isFallback;
  final bool hasFallback;

  const WebViewDeviceScreen({
    super.key,
    required this.deviceEntry,
    required this.url,
    this.isFallback = false,
    this.hasFallback = false,
  });

  @override
  _WebViewDeviceScreenState createState() => _WebViewDeviceScreenState();
}

class _WebViewDeviceScreenState extends State<WebViewDeviceScreen> {
  InAppWebViewController? _controller;
  HttpServer? _proxyServer;

  final FocusNode _focusNode = FocusNode(
    skipTraversal: true,
    canRequestFocus: true,
  );

  bool _isLoading = true;

  /// TV : pointeur libre au lieu du saut d'élément en élément (touche Menu).
  bool _cursorMode = false;
  bool _hasTriedAuth = false;
  bool _proxyReady = false;
  bool _isDisposed = false;
  int _loadingProgress = 0;
  int _proxyPort = 0;
  DateTime? _lastProxyRestart;

  static const _bundledAssets = <String, String>{
    'bootstrap.min.js': 'web/js/bootstrap.min.js.gz',
    'jquery-min.js': 'web/js/jquery-min.js.gz',
    'justgage.min.js': 'web/js/justgage.min.js.gz',
    'raphael-min.js': 'web/js/raphael-min.js.gz',
    'masonry.pkgd.min.js': 'web/js/masonry.pkgd.min.js.gz',
    'chart.umd.min.js': 'web/js/chart.umd.min.js.gz',
    'chart-zoom.min.js': 'web/js/chart-zoom.min.js.gz',
    'bootstrap.min.css': 'web/css/bootstrap.min.css.gz',
  };
  static final Map<String, Uint8List> _assetCache = {};

  late String name;
  String? login;
  String? password;

  // --- Curseur TV ---
  double cursorX = 200;
  double cursorY = 200;
  double _currentStep = 15; // Vitesse initiale (accélère si touche maintenue)
  DateTime? _lastKeyTime;
  bool _showClickFeedback = false;

  @override
  void initState() {
    super.initState();

    final parts = widget.deviceEntry.split('|');
    name = parts[0];
    if ((parts.length == 5 || parts.length == 6) && parts[2] == 'auth') {
      login = parts[3];
      password = parts[4];
    }
    _startProxyAndLoad();
  }

  void _startProxyAndLoad() async {
    try {
      final server = await startProxy(
        targetBaseUrl: widget.url,
        username: login,
        password: password,
      );

      if (_isDisposed) {
        server.close(force: true);
        return;
      }

      _proxyServer = server;
      _proxyPort = server.port;

      setState(() => _proxyReady = true);
    } catch (e) {
      print("❌ Erreur proxy : $e");
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _focusNode.dispose();
    _controller = null;
    _proxyServer?.close(force: true);
    print("🛑 Proxy arrêté (WebView fermée)");
    super.dispose();
  }

  Future<void> _askForAuthentication() async {
    String tempLogin = "";
    String tempPassword = "";
    bool obscure = true;

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Text("🔐 Authentification requise"),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text("Cette page nécessite un identifiant."),
                    SizedBox(height: 12),
                    TextField(
                      decoration: InputDecoration(labelText: "Login"),
                      onChanged: (val) => tempLogin = val,
                      autofocus: true,
                    ),
                    TextField(
                      obscureText: obscure,
                      onChanged: (val) => tempPassword = val,
                      decoration: InputDecoration(
                        labelText: "Mot de passe",
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscure ? Icons.visibility_off : Icons.visibility,
                          ),
                          onPressed: () =>
                              setState(() => obscure = !obscure),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  child: Text("Annuler"),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                TextButton(
                  child: Text("Valider"),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            );
          },
        );
      },
    );

    if (tempLogin.isEmpty || tempPassword.isEmpty) return;

    // Sauvegarder les credentials
    final parts = widget.deviceEntry.split('|');
    if (parts.length >= 2) {
      // Préserver le fallback URL s'il existe (6ème champ)
      final fallback = (parts.length == 6 && parts[2] == 'auth') ? parts[5]
          : (parts.length == 3 && parts[2] != 'auth') ? parts[2] : '';
      var updatedEntry = "${parts[0]}|${parts[1]}|auth|$tempLogin|$tempPassword";
      if (fallback.isNotEmpty) updatedEntry += '|$fallback';

      final prefs = await SharedPreferences.getInstance();
      List<String> saved = prefs.getStringList('saved_devices') ?? [];

      saved.removeWhere((e) => e.startsWith("${parts[0]}|${parts[1]}"));
      saved.add(updatedEntry);
      await prefs.setStringList('saved_devices', saved);
    boxListChanged();

      // Mettre à jour les credentials en mémoire
      login = tempLogin;
      password = tempPassword;

      // Arrêter l'ancien proxy
      _proxyServer?.close(force: true);

      if (mounted) {
        setState(() {
          _proxyReady = false;
          _isLoading = true;
          _loadingProgress = 0;
        });
      }

      // Relancer le proxy avec les nouveaux credentials
      _startProxyAndLoad();
    }
  }


  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        // TV : pas d'AppBar (plein écran), le bouton Retour de la télécommande suffit
        appBar: TVDetector.isTV
            ? null
            : AppBar(
                leading: IconButton(
                  icon: Icon(Icons.arrow_back),
                  tooltip: "Page précédente",
                  onPressed: () async {
                    if (await _controller?.canGoBack() ?? false) {
                      _controller?.goBack();
                    }
                  },
                ),
                title: Row(
                  children: [
                    Flexible(child: Text("🔗 $name", overflow: TextOverflow.ellipsis)),
                    if (login != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 6.0),
                        child: Icon(Icons.lock_outline, size: 18),
                      ),
                    if (widget.hasFallback)
                      Padding(
                        padding: const EdgeInsets.only(left: 8.0),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: widget.isFallback
                                ? Colors.orange.withOpacity(0.15)
                                : Colors.green.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: widget.isFallback ? Colors.orange : Colors.green,
                              width: 1,
                            ),
                          ),
                          child: Text(
                            widget.isFallback ? "Local" : "Tunnel",
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: widget.isFallback ? Colors.orange : Colors.green,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                actions: [
                  IconButton(
                    icon: Icon(Icons.refresh),
                    tooltip: "Rafraîchir",
                    onPressed: () {
                      _controller?.reload();
                    },
                  ),
                  IconButton(
                    icon: Icon(Icons.close),
                    tooltip: "Fermer",
                    onPressed: () {
                      Navigator.of(context).pop();
                    },
                  ),
                ],
              ),
        body: SafeArea(
          child: SizedBox.expand(
            child: _proxyReady
                ? (TVDetector.isTV ? _buildTVWebView() : _buildMobileWebView())
                : const Center(child: CircularProgressIndicator()),
          ),
        ),
      ),
    );
  }



  Timer? _okLongPress;
  bool _okWasLong = false;

  /// Bascule entre le saut d'élément en élément et le pointeur libre, gardé
  /// pour les pages que le premier ne sait pas parcourir.
  void _toggleCursorMode() {
    setState(() => _cursorMode = !_cursorMode);
    if (_cursorMode) {
      _controller?.evaluateJavascript(source: 'window.__lxNav && __lxNav.clear()');
    }
  }

  /// Clic de la touche OK : sur l'élément sélectionné, ou sous le pointeur.
  Future<void> _clickHere() async {
    if (!_cursorMode) {
      await _controller?.evaluateJavascript(
        source: 'window.__lxNav && __lxNav.activate()',
      );
      return;
    }
    setState(() => _showClickFeedback = true);
    await _simulateClickAt(cursorX, cursorY);
    await Future.delayed(const Duration(milliseconds: 200));
    if (mounted) setState(() => _showClickFeedback = false);
  }

  /// Calcule le step avec accélération : appuis rapides = mouvement plus grand.
  double _getAcceleratedStep() {
    final now = DateTime.now();
    if (_lastKeyTime != null && now.difference(_lastKeyTime!) < const Duration(milliseconds: 200)) {
      // Touche maintenue → accélérer (max 50px)
      _currentStep = (_currentStep + 5).clamp(15, 50);
    } else {
      // Nouvelle pression → reset
      _currentStep = 15;
    }
    _lastKeyTime = now;
    return _currentStep;
  }

  /// Scrolle la page web quand le curseur atteint les bords de l'écran.
  void _scrollWebViewIfNeeded(double step, String direction) {
    const edgeMargin = 60.0; // Zone de bord qui déclenche le scroll
    final size = MediaQuery.of(context).size;
    final scrollAmount = step * 2; // Scroll un peu plus que le mouvement curseur

    if (direction == 'up' && cursorY <= edgeMargin) {
      _controller?.evaluateJavascript(source: 'window.scrollBy(0, -$scrollAmount)');
    } else if (direction == 'down' && cursorY >= size.height - edgeMargin) {
      _controller?.evaluateJavascript(source: 'window.scrollBy(0, $scrollAmount)');
    } else if (direction == 'left' && cursorX <= edgeMargin) {
      _controller?.evaluateJavascript(source: 'window.scrollBy(-$scrollAmount, 0)');
    } else if (direction == 'right' && cursorX >= size.width - edgeMargin) {
      _controller?.evaluateJavascript(source: 'window.scrollBy($scrollAmount, 0)');
    }
  }

  Widget _buildTVWebView() {
    return KeyboardListener(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: (KeyEvent event) async {
        if (event is KeyDownEvent && isMenuKey(event.logicalKey)) {
          _toggleCursorMode();
          return;
        }
        // OK : court, il clique ; maintenu, il bascule de mode — la plupart
        // des télécommandes n'ont pas de touche Menu.
        if (isSelectKey(event.logicalKey)) {
          if (event is KeyDownEvent) {
            _okLongPress?.cancel();
            _okWasLong = false;
            _okLongPress = Timer(const Duration(milliseconds: 600), () {
              _okWasLong = true;
              _toggleCursorMode();
            });
          } else if (event is KeyUpEvent) {
            _okLongPress?.cancel();
            if (!_okWasLong) await _clickHere();
          }
          return;
        }
        if (!_cursorMode && (event is KeyDownEvent || event is KeyRepeatEvent)) {
          final direction = switch (event.logicalKey) {
            LogicalKeyboardKey.arrowUp => 'up',
            LogicalKeyboardKey.arrowDown => 'down',
            LogicalKeyboardKey.arrowLeft => 'left',
            LogicalKeyboardKey.arrowRight => 'right',
            _ => null,
          };
          if (direction != null) {
            await _controller?.evaluateJavascript(
              source: 'window.__lxNav && __lxNav.move("$direction")',
            );
          }
          return;
        }
        if (event is KeyDownEvent || event is KeyRepeatEvent) {
          final size = MediaQuery.of(context).size;
          final step = _getAcceleratedStep();
          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            setState(() => cursorY = (cursorY - step).clamp(0, size.height));
            _scrollWebViewIfNeeded(step, 'up');
          } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            setState(() => cursorY = (cursorY + step).clamp(0, size.height));
            _scrollWebViewIfNeeded(step, 'down');
          } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            setState(() => cursorX = (cursorX - step).clamp(0, size.width));
            _scrollWebViewIfNeeded(step, 'left');
          } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            setState(() => cursorX = (cursorX + step).clamp(0, size.width));
            _scrollWebViewIfNeeded(step, 'right');
          }
        }
      },
      child: Stack(
        children: [
          _buildInAppWebView(),
          if (_isLoading) _buildLoadingOverlay(),
          // Rappel discret du mode en cours et de la touche qui en change.
          Positioned(
            right: 16,
            bottom: 12,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  _cursorMode
                      ? 'Pointeur libre · OK maintenu : revenir aux éléments'
                      : '← → ↑ ↓ éléments · OK cliquer · OK maintenu : pointeur libre',
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
            ),
          ),
          // Curseur TV (plus grand, avec ombre et feedback de clic)
          if (_cursorMode)
          Positioned(
            left: cursorX - 12,
            top: cursorY - 12,
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 100),
                width: _showClickFeedback ? 32 : 24,
                height: _showClickFeedback ? 32 : 24,
                transform: _showClickFeedback
                    ? (Matrix4.identity()..translate(-4.0, -4.0))
                    : Matrix4.identity(),
                decoration: BoxDecoration(
                  color: _showClickFeedback
                      ? Colors.blue.withOpacity(0.5)
                      : Colors.white.withOpacity(0.9),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _showClickFeedback ? Colors.white : const Color(0xFF1B75BC),
                    width: 2.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.3),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileWebView() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        FocusScope.of(context).requestFocus(FocusNode());
      },
      child: Stack(
        children: [
          _buildInAppWebView(),
          if (_isLoading) _buildLoadingOverlay(),
        ],
      ),
    );
  }

  Widget _buildLoadingOverlay() {
    return Container(
      color: Colors.white,
      child: Center(
        child: CircularProgressIndicator(
          valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF1B75BC)),
          strokeWidth: 3,
        ),
      ),
    );
  }

  Widget _buildInAppWebView() {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri("http://127.0.0.1:$_proxyPort/")),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        useShouldOverrideUrlLoading: false,
        useOnDownloadStart: true,
        useHybridComposition: Platform.isAndroid,
        transparentBackground: false,
        cacheEnabled: true,
        domStorageEnabled: true,
        cacheMode: CacheMode.LOAD_DEFAULT,
      ),
      // Les exports de la box (CSV de l'historique) sont des liens blob:,
      // révoqués une seconde après le clic : trop tôt pour que l'application
      // les relise. La révocation est donc retardée d'une minute.
      initialUserScripts: UnmodifiableListView([
        UserScript(
          source: _deferBlobRevoke,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
        if (Platform.isIOS)
          UserScript(
            source: _iosDownloadFlag,
            injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          ),
      ]),
      onWebViewCreated: (controller) {
        _controller = controller;
        if (Platform.isIOS) {
          controller.addJavaScriptHandler(
            handlerName: 'lxDownload',
            callback: (args) {
              final url = args.isNotEmpty ? '${args[0]}' : '';
              if (url.isEmpty) return null;
              _handleDownload(DownloadStartRequest(
                url: WebUri(url),
                contentLength: -1,
                suggestedFilename: args.length > 1 ? '${args[1]}' : null,
              ));
              return null;
            },
          );
        }
      },
      onLoadStart: (controller, url) {
        if (mounted) {
          setState(() {
            _isLoading = true;
            _loadingProgress = 0;
          });
        }
      },
      onProgressChanged: (controller, progress) {
        if (mounted) {
          setState(() => _loadingProgress = progress);
        }
      },
      onLoadStop: (controller, url) async {
        if (mounted) {
          setState(() => _isLoading = false);
        }

        // TV : zoom à 60% pour afficher plus de contenu sur grand écran, et
        // navigation aux flèches d'élément en élément.
        if (TVDetector.isTV) {
          await controller.evaluateJavascript(
            source: "document.body.style.zoom = '60%';",
          );
          await controller.evaluateJavascript(source: tvWebNavigationScript);
        }

        // Détecter si la page de login ESP32 s'affiche dans la WebView
        final hasLoginForm = await controller.evaluateJavascript(
          source: "document.querySelector('form[action=\"/login\"]') !== null",
        );
        if (hasLoginForm == true || hasLoginForm == 'true') {
          if (login != null && password != null) {
            // Cooldown : éviter les boucles de redémarrage du proxy (10s minimum)
            final now = DateTime.now();
            if (_lastProxyRestart != null && now.difference(_lastProxyRestart!) < const Duration(seconds: 10)) {
              return;
            }
            _lastProxyRestart = now;
            // Credentials déjà sauvegardés mais session expirée : relancer le proxy
            _proxyServer?.close(force: true);
            if (mounted) {
              setState(() {
                _proxyReady = false;
                _isLoading = true;
                _loadingProgress = 0;
              });
            }
            _startProxyAndLoad();
          } else if (!_hasTriedAuth) {
            // Pas de credentials : afficher le dialog d'auth LiXee-Assist
            _hasTriedAuth = true;
            await _askForAuthentication();
          }
        }
      },
      onReceivedHttpAuthRequest: (controller, challenge) async {
        // Fournir automatiquement les credentials si disponibles
        if (login != null && password != null) {
          print("🔐 Auth demandée par ${challenge.protectionSpace.host} → envoi credentials");
          return HttpAuthResponse(
            username: login!,
            password: password!,
            action: HttpAuthResponseAction.PROCEED,
          );
        }
        print("🔐 Auth demandée mais pas de credentials stockés");
        return HttpAuthResponse(action: HttpAuthResponseAction.CANCEL);
      },
      onLoadError: (controller, url, code, message) {
        print("❌ WebView error: $code - $message");
      },
      onLoadHttpError: (controller, url, statusCode, description) async {
        print("❌ Erreur HTTP $statusCode pour $url");

        // Ne pas demander l'auth si les credentials sont déjà configurés
        if ((statusCode == 401 || statusCode == 403) && !_hasTriedAuth && login == null) {
          _hasTriedAuth = true;
          await _askForAuthentication();
        }
      },
      shouldInterceptRequest: (controller, request) async {
        final path = request.url.path;
        if (!path.endsWith('.js') && !path.endsWith('.css')) return null;

        final filename = path.split('/').last;
        final assetPath = _bundledAssets[filename];
        if (assetPath == null) return null;

        final contentType = filename.endsWith('.css')
            ? 'text/css'
            : 'application/javascript';

        try {
          if (!_assetCache.containsKey(filename)) {
            final compressed = await rootBundle.load(assetPath);
            final decompressed = gzip.decode(compressed.buffer.asUint8List());
            _assetCache[filename] = Uint8List.fromList(decompressed);
          }
          print('[ASSET] Serving $filename from local assets (${_assetCache[filename]!.length} bytes)');
          return WebResourceResponse(
            contentType: contentType,
            contentEncoding: 'utf-8',
            data: _assetCache[filename],
            statusCode: 200,
            reasonPhrase: 'OK',
          );
        } catch (e) {
          print('[ASSET] Failed to load $assetPath: $e');
          return null;
        }
      },
      onDownloadStartRequest: (controller, request) async {
        await _handleDownload(request);
      },
    );
  }

  /// Injecté dans chaque page : retarde la révocation des liens blob:, et
  /// retient le nom de fichier (`a.download`) que la page donne à chacun,
  /// qu'Android ne transmet pas pour un blob.
  static const _deferBlobRevoke = '''
(function () {
  var revoke = URL.revokeObjectURL.bind(URL);
  URL.revokeObjectURL = function (u) {
    setTimeout(function () { revoke(u); }, 60000);
  };
  window.__lxDownloadNames = {};
  // iOS affiche un CSV au lieu de le télécharger : le lien y est confié à
  // l'application, qui l'enregistre elle-même (voir _iosDownloadFlag).
  function handOver(a) {
    if (!window.__lxInterceptDownloads || !window.flutter_inappwebview) return false;
    if (!a.download || !/^(blob|data):/.test(a.href)) return false;
    window.flutter_inappwebview.callHandler('lxDownload', a.href, a.download);
    return true;
  }
  var click = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    if (this.download && this.href) window.__lxDownloadNames[this.href] = this.download;
    if (handOver(this)) return;
    return click.apply(this, arguments);
  };
  document.addEventListener('click', function (e) {
    var a = e.target && e.target.closest ? e.target.closest('a[download]') : null;
    if (!a) return;
    window.__lxDownloadNames[a.href] = a.download;
    if (handOver(a)) e.preventDefault();
  }, true);
})();
''';

  /// Sur iOS seulement : le plugin ne signale un téléchargement que si
  /// WebKit ne sait pas afficher le fichier, ce qui n'est jamais le cas d'un
  /// CSV (`text/csv`) — il l'ouvrirait comme une page. Android, lui, signale
  /// déjà ces liens par onDownloadStartRequest.
  static const _iosDownloadFlag = 'window.__lxInterceptDownloads = true;';

  /// Le nom que la page a donné au lien [url], s'il est connu.
  Future<String?> _pageFileName(String url) async {
    try {
      final result = await _controller?.callAsyncJavaScript(
        functionBody: 'return (window.__lxDownloadNames || {})[url] || null;',
        arguments: {'url': url},
      );
      final name = result?.value;
      if (name is! String) return null;
      // Un nom de fichier, jamais un chemin.
      final clean = name.split(RegExp(r'[/\\]')).last.trim();
      return clean.isEmpty ? null : clean;
    } catch (_) {
      return null;
    }
  }

  /// Le contenu d'un lien blob: ou data:, lu dans la page qui l'a créé :
  /// hors de la WebView, ces adresses ne mènent nulle part.
  Future<List<int>> _pageBytes(String url) async {
    if (url.startsWith('data:')) {
      return UriData.parse(url).contentAsBytes();
    }
    final result = await _controller?.callAsyncJavaScript(
      functionBody: '''
        const blob = await (await fetch(url)).blob();
        return await new Promise((ok, ko) => {
          const reader = new FileReader();
          reader.onload = () => ok(reader.result);
          reader.onerror = () => ko(String(reader.error));
          reader.readAsDataURL(blob);
        });
      ''',
      arguments: {'url': url},
    );
    final value = result?.value;
    if (result?.error != null || value is! String || !value.contains(',')) {
      throw Exception(result?.error ?? 'fichier illisible');
    }
    return base64Decode(value.substring(value.indexOf(',') + 1));
  }

  Future<void> _handleDownload(DownloadStartRequest request) async {
    final url = request.url.toString();
    final inPage = url.startsWith('blob:') || url.startsWith('data:');
    final suggestedName =
        (inPage ? await _pageFileName(url) : null) ??
        request.suggestedFilename ??
        (inPage ? '' : url.split('/').last.split('?').first);
    final filename = suggestedName.isNotEmpty ? suggestedName : 'export.csv';

    print('[DOWNLOAD] $filename from $url');

    try {
      final List<int> bytes;
      if (inPage) {
        bytes = await _pageBytes(url);
      } else {
        final client = HttpClient();
        final req = await client.getUrl(Uri.parse(url));
        final response = await req.close();
        bytes = [];
        await for (final chunk in response) {
          bytes.addAll(chunk);
        }
        client.close();
      }

      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Enregistrer le fichier',
        fileName: filename,
        bytes: Uint8List.fromList(bytes),
      );

      if (savedPath == null) {
        print('[DOWNLOAD] Annulé par l\'utilisateur');
        return;
      }

      print('[DOWNLOAD] Saved to $savedPath (${bytes.length} bytes)');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$filename enregistré'),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      print('[DOWNLOAD] Error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erreur de téléchargement : $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _simulateClickAt(double x, double y) async {
    try {
      await _controller?.evaluateJavascript(source: '''
        var el = document.elementFromPoint($x, $y);
        if (el) el.click();
      ''');
      print('✅ Clic simulé à ($x, $y)');
    } catch (e) {
      print('❌ Erreur clic JS: $e');
    }
  }
}
