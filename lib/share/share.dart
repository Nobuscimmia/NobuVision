/// Avvio della condivisione: catalogo firmato (pubblicato e importato) e
/// aggiornamenti dell'app da un canale. Una riga in `main.dart`, dopo
/// `initAppDir()` e dopo aver creato il repository.
library;

import 'dart:async';

import '../data/repository.dart';
import 'catalog_import.dart';
import 'catalog_publish.dart';
import 'updater.dart';

export 'catalog_import.dart' show CatalogImporter;
export 'catalog_publish.dart' show CatalogPublisher;
export 'updater.dart' show ShareUpdater;

/// Fa partire i giri periodici: pubblicazione (ogni 10 min, se attiva),
/// rilettura dei cataloghi importati (ogni ora) e un controllo degli
/// aggiornamenti appena Telegram e' collegato. Tutto aspetta Telegram da
/// solo: senza account collegato non succede niente.
void avviaCondivisione(MediaRepository repo) {
  CatalogPublisher.perApp(repo).avvia();
  CatalogImporter.perApp(repo).avvia();
  unawaited(ShareUpdater.instance.controllaAllAvvio());
}
