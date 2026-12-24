/// Legge una pagina con una WebView quando il sito, a una richiesta normale,
/// risponde con la paginetta di controllo.
///
/// Lo usa solo Anna's Archive. Non mostra mai finestre: se la pagina non
/// arriva si rinuncia, e chi chiama lo dice.
library;

import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/diag.dart';

class CloudflareSolver {
  CloudflareSolver._();
  static final instance = CloudflareSolver._();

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

  /// Apre [url] nella WebView, aspetta che la sfida passi e ritorna l'HTML
  /// della pagina **cosi' com'e' arrivata al browser**.
  ///
  /// Si va proprio su quella pagina, invece di chiederla con un `fetch` da
  /// un'altra: DDoS-Guard mette il controllo sul singolo percorso.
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

  static const uaBrowser =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
}
