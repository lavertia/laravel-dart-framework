import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/i18n/generated/translations.g.dart';

/// Non-sensitive UI preference. Tokens and user data are never hydrated.
final class ApplicationStartCubit extends Cubit<AppLocale> {
  ApplicationStartCubit() : super(LocaleSettings.setLocaleSync(AppLocale.en));

  void changeLanguage(AppLocale locale) {
    LocaleSettings.setLocaleSync(locale);
    emit(locale);
  }
}
