#!/usr/bin/env python3
"""Run `flutter gen-l10n` and restore Flutter 3.50 UI delegate imports.

Flutter 3.50 splits `GlobalMaterialLocalizations` and
`GlobalCupertinoLocalizations` into `package:material_ui` and
`package:cupertino_ui`, while `gen-l10n` still emits the legacy
`package:flutter_localizations/flutter_localizations.dart` wildcard import.
Run this helper whenever editing `lib/l10n/*.arb`.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PUBSPEC = ROOT / "pubspec.yaml"
APP_L10N = ROOT / "lib/l10n/app_localizations.dart"

LEGACY_HEADER = """import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;"""

MODERN_HEADER = """import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:intl/intl.dart' as intl;
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;"""


def main() -> int:
    flutter_bin = shutil.which("flutter") or "/home/pecca/Development/flutter/bin/flutter"
    original_pubspec = PUBSPEC.read_text(encoding="utf-8")
    toggled = "  generate: false" in original_pubspec
    try:
        if toggled:
            PUBSPEC.write_text(
                original_pubspec.replace("  generate: false", "  generate: true", 1),
                encoding="utf-8",
            )
        result = subprocess.run([flutter_bin, "gen-l10n"], cwd=ROOT, check=False)
        if result.returncode != 0:
            return result.returncode
    finally:
        if toggled:
            PUBSPEC.write_text(original_pubspec, encoding="utf-8")

    content = APP_L10N.read_text(encoding="utf-8")
    if LEGACY_HEADER in content:
        APP_L10N.write_text(
            content.replace(LEGACY_HEADER, MODERN_HEADER, 1),
            encoding="utf-8",
        )
        print("Restored material_ui/cupertino_ui delegate imports in app_localizations.dart.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
