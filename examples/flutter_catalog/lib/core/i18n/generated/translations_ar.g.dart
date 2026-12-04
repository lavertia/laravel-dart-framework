///
/// Generated file. Do not edit.
///
// coverage:ignore-file
// ignore_for_file: type=lint, unused_import
// dart format off

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:slang/generated.dart';
import 'translations.g.dart';

// Path: <root>
class TranslationsAr extends Translations with BaseTranslations<AppLocale, Translations> {
	/// You can call this constructor and build your own translation instance of this locale.
	/// Constructing via the enum [AppLocale.build] is preferred.
	TranslationsAr({Map<String, Node>? overrides, PluralResolver? cardinalResolver, PluralResolver? ordinalResolver, TranslationMetadata<AppLocale, Translations>? meta})
		: assert(overrides == null, 'Set "translation_overrides: true" in order to enable this feature.'),
		  _meta = meta ?? TranslationMetadata(
		    locale: AppLocale.ar,
		    overrides: overrides ?? {},
		    cardinalResolver: cardinalResolver,
		    ordinalResolver: ordinalResolver,
		  ),
		  super(cardinalResolver: cardinalResolver, ordinalResolver: ordinalResolver) {
		_meta.setFlatMapFunction(_flatMapFunction);
	}

	/// Metadata for the translations of <ar>.
	final TranslationMetadata<AppLocale, Translations> _meta;
	@override TranslationMetadata<AppLocale, Translations> get $meta => _meta;

	/// Access flat map
	@override dynamic operator[](String key) => _meta.getTranslation(key) ?? super[key];

	late final TranslationsAr _root = this; // ignore: unused_field

	@override 
	TranslationsAr $copyWith({TranslationMetadata<AppLocale, Translations>? meta}) => TranslationsAr(meta: meta ?? this.$meta);

	// Translations
	@override String get appName => 'كتالوج Laravel Dart';
	@override String get language => 'English';
	@override String get signIn => 'تسجيل الدخول';
	@override String get signOut => 'تسجيل الخروج';
	@override String get email => 'البريد الإلكتروني';
	@override String get password => 'كلمة المرور';
	@override String get loginTitle => 'كتالوجك متصل بالخادم.';
	@override String get loginSubtitle => 'سجّل الدخول بحساب أُنشئ في خادم Laravel Dart.';
	@override String get sessionRestoring => 'جارٍ التحقق من الجلسة…';
	@override String get emailRequired => 'أدخل بريدك الإلكتروني.';
	@override String get emailInvalid => 'أدخل بريدًا إلكترونيًا صالحًا.';
	@override String get passwordRequired => 'أدخل كلمة المرور.';
	@override String get catalog => 'المنتجات';
	@override String get catalogSubtitle => 'تصفّح الكتالوج المشترك. يتحقق الخادم من صلاحية كل تعديل.';
	@override String get newProduct => 'منتج جديد';
	@override String get editProduct => 'تعديل المنتج';
	@override String get productName => 'اسم المنتج';
	@override String get sku => 'رمز المنتج';
	@override String get category => 'الفئة';
	@override String get uncategorized => 'دون فئة';
	@override String get save => 'حفظ';
	@override String get cancel => 'إلغاء';
	@override String get delete => 'حذف';
	@override String get edit => 'تعديل';
	@override String get refresh => 'تحديث';
	@override String get retry => 'إعادة المحاولة';
	@override String get loading => 'جارٍ التحميل…';
	@override String get saving => 'جارٍ الحفظ…';
	@override String get previous => 'الصفحة السابقة';
	@override String get next => 'الصفحة التالية';
	@override String pageOf({required Object page, required Object pages, required Object total}) => 'الصفحة ${page} من ${pages} · ${total} منتج';
	@override String get emptyTitle => 'الكتالوج فارغ';
	@override String get emptyBody => 'يمكن للمشرف إنشاء المنتج الأول.';
	@override String get errorTitle => 'تعذّر تحميل الكتالوج';
	@override String get permissionNotice => 'صلاحية القراءة فقط. يمكن للمشرف إدارة المنتجات.';
	@override String get nameRequired => 'أدخل اسمًا يتراوح بين حرف واحد و٢٠٠ حرف.';
	@override String get skuRequired => 'أدخل رمزًا يتراوح بين حرف واحد و٦٤ حرفًا.';
	@override String get skuImmutable => 'رمز المنتج ثابت بعد الإنشاء. تسمح الواجهة بتعديل الاسم فقط.';
	@override String get deleteTitle => 'هل تريد حذف هذا المنتج؟';
	@override String deleteBody({required Object name}) => 'سيُحذف ${name} من الكتالوج المشترك.';
	@override String get saved => 'حُفظ المنتج.';
	@override String get deleted => 'حُذف المنتج.';
	@override String get close => 'إغلاق';
	@override String get keyboardHint => 'استخدم Tab للتنقّل بين الحقول وEnter للإرسال.';
	@override String get sessionExpired => 'انتهت الجلسة. سجّل الدخول مجددًا.';
	@override String get invalidCredentials => 'البريد الإلكتروني أو كلمة المرور غير صحيحة.';
	@override String get forbidden => 'لا يملك حسابك صلاحية تنفيذ هذا الإجراء.';
	@override String get networkError => 'تعذّر الاتصال بالخادم. تحقّق من الاتصال وأعد المحاولة.';
	@override String get validationError => 'تحقّق من الحقول ثم أعد المحاولة.';
	@override String get conflictError => 'رمز المنتج مستخدم. اختر رمزًا آخر.';
	@override String get notFoundError => 'المنتج لم يعد موجودًا. حدّث الكتالوج.';
	@override String get rateLimited => 'محاولات كثيرة. انتظر قليلًا قبل المحاولة مجددًا.';
	@override String get storageError => 'تعذّر الوصول إلى الجلسة الآمنة. افتح قفل الجهاز وأعد المحاولة.';
	@override String get serverError => 'تعذّر على الخادم إكمال الطلب. أعد المحاولة.';
	@override String get unknownError => 'تعذّر إكمال الطلب. أعد المحاولة.';
	@override String get localLogout => 'تم تسجيل الخروج من هذا الجهاز، لكن تعذّر تأكيد إلغاء الجلسة في الخادم.';
	@override String get webSessionNotice => 'تستمر جلسة الويب ما دامت هذه الصفحة مفتوحة.';
	@override String get configurationError => 'اضبط عنوان API_BASE_URL صالحًا قبل تشغيل التطبيق.';
	@override String get logoutStorageError => 'قد تبقى بيانات الدخول محفوظة على الجهاز. افتح قفله وأعد فتح التطبيق ثم سجّل الخروج مجددًا.';
	@override String get showPassword => 'إظهار كلمة المرور';
	@override String get hidePassword => 'إخفاء كلمة المرور';
}

/// The flat map containing all translations for locale <ar>.
/// Only for edge cases! For simple maps, use the map function of this library.
///
/// The Dart AOT compiler has issues with very large switch statements,
/// so the map is split into smaller functions (512 entries each).
extension on TranslationsAr {
	dynamic _flatMapFunction(String path) {
		return switch (path) {
			'appName' => 'كتالوج Laravel Dart',
			'language' => 'English',
			'signIn' => 'تسجيل الدخول',
			'signOut' => 'تسجيل الخروج',
			'email' => 'البريد الإلكتروني',
			'password' => 'كلمة المرور',
			'loginTitle' => 'كتالوجك متصل بالخادم.',
			'loginSubtitle' => 'سجّل الدخول بحساب أُنشئ في خادم Laravel Dart.',
			'sessionRestoring' => 'جارٍ التحقق من الجلسة…',
			'emailRequired' => 'أدخل بريدك الإلكتروني.',
			'emailInvalid' => 'أدخل بريدًا إلكترونيًا صالحًا.',
			'passwordRequired' => 'أدخل كلمة المرور.',
			'catalog' => 'المنتجات',
			'catalogSubtitle' => 'تصفّح الكتالوج المشترك. يتحقق الخادم من صلاحية كل تعديل.',
			'newProduct' => 'منتج جديد',
			'editProduct' => 'تعديل المنتج',
			'productName' => 'اسم المنتج',
			'sku' => 'رمز المنتج',
			'category' => 'الفئة',
			'uncategorized' => 'دون فئة',
			'save' => 'حفظ',
			'cancel' => 'إلغاء',
			'delete' => 'حذف',
			'edit' => 'تعديل',
			'refresh' => 'تحديث',
			'retry' => 'إعادة المحاولة',
			'loading' => 'جارٍ التحميل…',
			'saving' => 'جارٍ الحفظ…',
			'previous' => 'الصفحة السابقة',
			'next' => 'الصفحة التالية',
			'pageOf' => ({required Object page, required Object pages, required Object total}) => 'الصفحة ${page} من ${pages} · ${total} منتج',
			'emptyTitle' => 'الكتالوج فارغ',
			'emptyBody' => 'يمكن للمشرف إنشاء المنتج الأول.',
			'errorTitle' => 'تعذّر تحميل الكتالوج',
			'permissionNotice' => 'صلاحية القراءة فقط. يمكن للمشرف إدارة المنتجات.',
			'nameRequired' => 'أدخل اسمًا يتراوح بين حرف واحد و٢٠٠ حرف.',
			'skuRequired' => 'أدخل رمزًا يتراوح بين حرف واحد و٦٤ حرفًا.',
			'skuImmutable' => 'رمز المنتج ثابت بعد الإنشاء. تسمح الواجهة بتعديل الاسم فقط.',
			'deleteTitle' => 'هل تريد حذف هذا المنتج؟',
			'deleteBody' => ({required Object name}) => 'سيُحذف ${name} من الكتالوج المشترك.',
			'saved' => 'حُفظ المنتج.',
			'deleted' => 'حُذف المنتج.',
			'close' => 'إغلاق',
			'keyboardHint' => 'استخدم Tab للتنقّل بين الحقول وEnter للإرسال.',
			'sessionExpired' => 'انتهت الجلسة. سجّل الدخول مجددًا.',
			'invalidCredentials' => 'البريد الإلكتروني أو كلمة المرور غير صحيحة.',
			'forbidden' => 'لا يملك حسابك صلاحية تنفيذ هذا الإجراء.',
			'networkError' => 'تعذّر الاتصال بالخادم. تحقّق من الاتصال وأعد المحاولة.',
			'validationError' => 'تحقّق من الحقول ثم أعد المحاولة.',
			'conflictError' => 'رمز المنتج مستخدم. اختر رمزًا آخر.',
			'notFoundError' => 'المنتج لم يعد موجودًا. حدّث الكتالوج.',
			'rateLimited' => 'محاولات كثيرة. انتظر قليلًا قبل المحاولة مجددًا.',
			'storageError' => 'تعذّر الوصول إلى الجلسة الآمنة. افتح قفل الجهاز وأعد المحاولة.',
			'serverError' => 'تعذّر على الخادم إكمال الطلب. أعد المحاولة.',
			'unknownError' => 'تعذّر إكمال الطلب. أعد المحاولة.',
			'localLogout' => 'تم تسجيل الخروج من هذا الجهاز، لكن تعذّر تأكيد إلغاء الجلسة في الخادم.',
			'webSessionNotice' => 'تستمر جلسة الويب ما دامت هذه الصفحة مفتوحة.',
			'configurationError' => 'اضبط عنوان API_BASE_URL صالحًا قبل تشغيل التطبيق.',
			'logoutStorageError' => 'قد تبقى بيانات الدخول محفوظة على الجهاز. افتح قفله وأعد فتح التطبيق ثم سجّل الخروج مجددًا.',
			'showPassword' => 'إظهار كلمة المرور',
			'hidePassword' => 'إخفاء كلمة المرور',
			_ => null,
		};
	}
}
