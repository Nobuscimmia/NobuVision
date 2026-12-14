/// Da dove arriva una copertina.
///
/// Fino a ieri erano tutte indirizzi web. Da quando si puo' compilare la
/// scheda a mano possono anche essere **immagini sul disco**, e le due cose
/// si caricano in modi diversi: passare un percorso a un caricatore di rete
/// non da' errore, da' un riquadro vuoto e basta.
library;

import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// L'immagine giusta per una copertina, o null se non c'e' niente da mostrare.
ImageProvider? posterProvider(String? poster) {
  if (poster == null || poster.trim().isEmpty) return null;
  final p = poster.trim();
  if (p.startsWith('http://') || p.startsWith('https://')) {
    return CachedNetworkImageProvider(p);
  }
  // Un file scelto a mano: se e' stato spostato meglio il segnaposto che
  // un'eccezione a ogni ridisegno della griglia.
  final f = File(p);
  return f.existsSync() ? FileImage(f) : null;
}
