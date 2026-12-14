/// Supera il controllo anti-bot di Cloudflare usando una vera WebView.
///
/// Cloudflare non guarda solo gli header: manda una paginetta con del
/// JavaScript da eseguire e, se il risultato torna, rilascia un cookie
/// (`cf_clearance`) che vale per un po'. Un client HTTP quel JavaScript non
/// puo' eseguirlo — per questo `package:http` prende sempre 403 mentre il
/// browser entra senza che l'utente se ne accorga.
///
/// La soluzione e' far fare il lavoro a un motore di browser vero, prendersi
/// il cookie e riusarlo nelle richieste normali. E' lo stesso schema che in
/// NobuStream serve a Z-Library con Playwright.
///
/// **Il cookie e' legato all'indirizzo IP e allo User-Agent**: si deve usare
/// esattamente lo stesso UA della WebView, altrimenti Cloudflare lo rifiuta.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/diag.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../main.dart';

/// Il lasciapassare ottenuto: cookie + lo User-Agent con cui e' stato preso.
class CfPass {
  final String cookie;
  final String userAgent;
  final DateTime preso;

  const CfPass({
    required this.cookie,
    required this.userAgent,
    required this.preso,
  });

  /// I `cf_clearance` durano una mezz'ora abbondante; dopo si rifa'. Meglio
  /// buttarlo prima che scada, invece di scoprire il blocco a meta' film.
  bool get scaduto => DateTime.now().difference(preso) > const Duration(minutes: 25);

  Map<String, String> get headers => {
        'Cookie': cookie,
        'User-Agent': userAgent,
      };
}

class CloudflareSolver {
  CloudflareSolver._();
  static final instance = CloudflareSolver._();

  final Map<String, CfPass> _passi = {};
  Future<CfPass?>? _inCorso;

  /// Il lasciapassare valido per un sito, se c'e'.
  CfPass? valido(String host) {
    final p = _passi[host];
    if (p == null || p.scaduto) return null;
    return p;
  }

  /// Riconosce una pagina-sfida, di Cloudflare o di DDoS-Guard.
  ///
  /// Serve per capire se quello che e' arrivato e' il contenuto o solo il
  /// portiere: entrambi rispondono con una paginetta di attesa, e la
  /// differenza e' solo nel testo.
  static bool eSfida(String titolo, String corpo) =>
      titolo.contains('Just a moment') ||
      titolo.contains('DDoS-Guard') ||
      titolo.contains('Checking your browser') ||
      corpo.contains('cf-browser-verification') ||
      corpo.contains('challenge-platform') ||
      corpo.contains('ddos-guard/js-challenge');

  /// Apre la pagina in una WebView nascosta e aspetta che la sfida passi.
  ///
  /// Ritorna null se non ce la fa entro [attesa]: in quel caso non si insiste,
  /// il sito potrebbe aver alzato il livello a una sfida con la spunta da
  /// cliccare, e allora serve l'utente.
  Future<CfPass?> risolvi(
    String url, {
    Duration attesa = const Duration(seconds: 30),
  }) {
    // Una richiesta alla volta: se tre video partono insieme non si aprono
    // tre WebView a risolvere la stessa sfida.
    return _inCorso ??= _risolvi(url, attesa).whenComplete(() {
      _inCorso = null;
    });
  }

  Future<CfPass?> _risolvi(String url, Duration attesa) async {
    final host = Uri.parse(url).host;
    final gia = valido(host);
    if (gia != null) return gia;

    diag('cloudflare: apro una WebView per $host');
    final completer = Completer<CfPass?>();
    HeadlessInAppWebView? webView;
    Timer? scadenza;

    Future<void> chiudi(CfPass? esito) async {
      if (completer.isCompleted) return;
      scadenza?.cancel();
      completer.complete(esito);
      await webView?.dispose();
    }

    /// Cerca il cookie: se c'e', la sfida e' passata.
    Future<void> guarda(InAppWebViewController c) async {
      if (await raccogli(c, host)) await chiudi(_passi[host]);
    }

    try {
      diag('cloudflare: provo con la WebView nascosta');
      webView = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(url: WebUri(url)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          clearCache: false,
          // Un UA da browser vero: con quello di serie della WebView di
          // sistema alcune sfide non partono nemmeno.
          userAgent: uaBrowser,
        ),
        onLoadStop: (c, _) async => guarda(c),
        // La sfida ricarica la pagina da sola una o due volte: si guarda a
        // ogni cambio di indirizzo, non solo al primo caricamento.
        onUpdateVisitedHistory: (c, _, _) async => guarda(c),
        onReceivedError: (_, _, e) =>
            diag('cloudflare: errore WebView ${e.description}'),
      );
      scadenza = Timer(attesa, () {
        diag('cloudflare: la WebView nascosta non ce l\'ha fatta');
        chiudi(null);
      });
      await webView.run();
      final esito = await completer.future;
      if (esito != null) return esito;
    } catch (e) {
      diag('cloudflare: WebView nascosta non disponibile ($e)');
      await chiudi(null);
    }
    // Seconda strada: la si mostra. Alcune sfide vogliono una spunta
    // cliccata, e comunque una finestra che si apre e si chiude da sola
    // spiega meglio di un'attesa muta cosa sta succedendo.
    return _aVista(url, host);
  }

  /// Mostra la verifica in una finestrella. Si chiude da sola appena il
  /// lasciapassare arriva.
  Future<CfPass?> _aVista(String url, String host) async {
    final nav = chiaveNavigatore.currentState;
    if (nav == null) {
      diag('cloudflare: nessuna finestra disponibile, rinuncio');
      return null;
    }
    diag('cloudflare: mostro la verifica all\'utente');
    await nav.push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _SchermataVerifica(url: url, host: host),
    ));
    final p = valido(host);
    diag(p == null
        ? 'cloudflare: chiusa senza lasciapassare'
        : 'cloudflare: lasciapassare preso a vista');
    return p;
  }


  /// Legge una risorsa del sito **da dentro il browser**.
  ///
  /// E' la strada piu' solida: invece di prendere il cookie e riusarlo con un
  /// client HTTP — dove basta uno User-Agent diverso o un IP che cambia per
  /// farlo rifiutare — si apre la pagina vera nella WebView, si lascia
  /// passare la sfida, e poi si chiede la risorsa con un `fetch` fatto dalla
  /// pagina stessa. Per Cloudflare e' il browser che chiede, quindi passa.
  ///
  /// Ritorna il corpo della risposta, o null se non ce la fa.
  Future<String?> leggiDalBrowser(
    String pagina,
    String risorsa, {
    Duration attesa = const Duration(seconds: 40),
  }) async {
    final completer = Completer<String?>();
    HeadlessInAppWebView? webView;
    Timer? scadenza;

    Future<void> chiudi(String? esito) async {
      if (completer.isCompleted) return;
      scadenza?.cancel();
      completer.complete(esito);
      await webView?.dispose();
    }

    try {
      diag('cloudflare: leggo $risorsa dal browser');
      webView = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(url: WebUri(pagina)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          userAgent: uaBrowser,
        ),
        onLoadStop: (c, url) async {
          // Finche' si e' sulla pagina della sfida non si chiede niente:
          // il fetch tornerebbe la sfida stessa.
          final titolo = await c.getTitle() ?? '';
          if (eSfida(titolo, '')) {
            diag('cloudflare: sfida in corso, aspetto');
            return;
          }
          try {
            final r = await c.callAsyncJavaScript(functionBody: """
              const r = await fetch(risorsa, {credentials: 'include'});
              return await r.text();
            """, arguments: {'risorsa': risorsa});
            final corpo = r?.value as String?;
            if (corpo != null && corpo.isNotEmpty) {
              diag('cloudflare: letti ${corpo.length} caratteri dal browser');
              await chiudi(corpo);
            }
          } catch (e) {
            diag('cloudflare: fetch nella pagina fallito ($e)');
          }
        },
        onReceivedError: (_, _, e) =>
            diag('cloudflare: errore WebView ${e.description}'),
      );
      scadenza = Timer(attesa, () {
        diag('cloudflare: tempo scaduto leggendo dal browser');
        chiudi(null);
      });
      await webView.run();
      return await completer.future;
    } catch (e) {
      diag('cloudflare: WebView non utilizzabile ($e)');
      await chiudi(null);
      return null;
    }
  }

  /// Apre [url] nella WebView, aspetta che la sfida passi e ritorna l'HTML
  /// della pagina **cosi' com'e' arrivata al browser**.
  ///
  /// Differenza con [leggiDalBrowser], che non e' un dettaglio: li' si apre una
  /// pagina e poi si chiede un'altra risorsa con `fetch`. Funziona con
  /// Cloudflare, che dopo la sfida lascia un cookie buono per tutto il sito.
  /// **DDoS-Guard invece mette la sfida sul singolo percorso**: su Anna's
  /// Archive la home entra liscia e `/search` no, e un `fetch` verso /search
  /// riporterebbe la sfida invece dei risultati, perche' dentro un fetch il
  /// JavaScript della sfida non viene eseguito. L'unico modo e' *andarci*, e
  /// lasciare che il browser la risolva navigando.
  ///
  /// Ritorna null se entro [attesa] non si arriva a una pagina vera.
  Future<String?> apriELeggi(
    String url, {
    Duration attesa = const Duration(seconds: 45),
  }) async {
    final completer = Completer<String?>();
    HeadlessInAppWebView? webView;
    Timer? scadenza;
    Timer? battito;

    Future<void> chiudi(String? esito) async {
      if (completer.isCompleted) return;
      scadenza?.cancel();
      battito?.cancel();
      completer.complete(esito);
      await webView?.dispose();
    }

    // La sfida di DDoS-Guard si ricarica da sola quando passa, ma non sempre
    // fa scattare `onLoadStop`: si controlla anche a intervalli, altrimenti si
    // resta ad aspettare un evento che non arriva.
    Future<void> prova(InAppWebViewController c) async {
      if (completer.isCompleted) return;
      try {
        final titolo = await c.getTitle() ?? '';
        // `callAsyncJavaScript` come altrove: `evaluateJavascript` su alcune
        // piattaforme riporta il valore gia' incartato e andrebbe sincastrato.
        final r = await c.callAsyncJavaScript(
            functionBody: 'return document.documentElement.outerHTML;');
        final html = r?.value as String?;
        if (html == null || html.isEmpty) return;
        if (eSfida(titolo, html)) {
          diag('anti-bot: sfida in corso su $url, aspetto');
          return;
        }
        diag('anti-bot: pagina letta dal browser (${html.length} caratteri)');
        await chiudi(html);
      } catch (e) {
        diag('anti-bot: lettura pagina fallita ($e)');
      }
    }

    try {
      diag('anti-bot: apro $url nel browser');
      webView = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(url: WebUri(url)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          userAgent: uaBrowser,
        ),
        onLoadStop: (c, _) => prova(c),
        onReceivedError: (_, _, e) =>
            diag('anti-bot: errore WebView ${e.description}'),
      );
      scadenza = Timer(attesa, () {
        diag('anti-bot: tempo scaduto su $url');
        chiudi(null);
      });
      await webView.run();
      final c = webView.webViewController;
      if (c != null) {
        battito =
            Timer.periodic(const Duration(seconds: 3), (_) => prova(c));
      }
      return await completer.future;
    } catch (e) {
      diag('anti-bot: WebView non utilizzabile ($e)');
      await chiudi(null);
      return null;
    }
  }

  /// Registra il lasciapassare letto dai cookie della WebView.
  Future<bool> raccogli(InAppWebViewController c, String host) async {
    try {
      final cookies =
          await CookieManager.instance().getCookies(url: WebUri('https://$host/'));
      final clearance = cookies.where((k) => k.name == 'cf_clearance').firstOrNull;
      if (clearance == null) return false;
      final ua = await c.evaluateJavascript(source: 'navigator.userAgent');
      _passi[host] = CfPass(
        cookie: cookies.map((k) => '${k.name}=${k.value}').join('; '),
        userAgent: '$ua',
        preso: DateTime.now(),
      );
      diag('cloudflare: lasciapassare ottenuto per $host');
      return true;
    } catch (e) {
      diag('cloudflare: lettura cookie fallita ($e)');
      return false;
    }
  }

  static const uaBrowser =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
}

/// La finestrella della verifica: dentro c'e' il sito vero, quindi se
/// Cloudflare chiede una spunta l'utente puo' darla.
class _SchermataVerifica extends StatelessWidget {
  final String url;
  final String host;

  const _SchermataVerifica({required this.url, required this.host});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: NobuTheme.surface,
      appBar: AppBar(
        title: Text(t('cf.title')),
        backgroundColor: NobuTheme.surface,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(t('cf.body'),
                style: const TextStyle(color: NobuTheme.textDim, height: 1.4)),
          ),
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(url)),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                userAgent: CloudflareSolver.uaBrowser,
              ),
              onLoadStop: (c, _) async {
                if (await CloudflareSolver.instance.raccogli(c, host) &&
                    context.mounted) {
                  Navigator.of(context).maybePop();
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
