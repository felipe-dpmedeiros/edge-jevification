import 'package:flutter/widgets.dart';

import 'generated/app_localizations.dart';
import 'generated/app_localizations_pt.dart';

export 'generated/app_localizations.dart';

extension AppCopy on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this) ?? portugueseCopy;
}

final portugueseCopy = AppLocalizationsPt();
