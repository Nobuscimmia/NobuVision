package com.nobuscimmia.nobuvision

import androidx.core.content.FileProvider

/// Presta l'APK scaricato all'installatore di Android. Una classe nostra, e
/// non FileProvider direttamente: due plugin che usano lo stesso nome nel
/// manifest si pestano i piedi.
class AggiornamentiProvider : FileProvider()
