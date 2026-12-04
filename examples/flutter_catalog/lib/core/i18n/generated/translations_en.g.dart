///
/// Generated file. Do not edit.
///
// coverage:ignore-file
// ignore_for_file: type=lint, unused_import
// dart format off

part of 'translations.g.dart';

// Path: <root>
typedef TranslationsEn = Translations; // ignore: unused_element
class Translations with BaseTranslations<AppLocale, Translations> {
	/// Returns the current translations of the given [context].
	///
	/// Usage:
	/// final t = Translations.of(context);
	static Translations of(BuildContext context) => InheritedLocaleData.of<AppLocale, Translations>(context).translations;

	/// You can call this constructor and build your own translation instance of this locale.
	/// Constructing via the enum [AppLocale.build] is preferred.
	Translations({Map<String, Node>? overrides, PluralResolver? cardinalResolver, PluralResolver? ordinalResolver, TranslationMetadata<AppLocale, Translations>? meta})
		: assert(overrides == null, 'Set "translation_overrides: true" in order to enable this feature.'),
		  _meta = meta ?? TranslationMetadata(
		    locale: AppLocale.en,
		    overrides: overrides ?? {},
		    cardinalResolver: cardinalResolver,
		    ordinalResolver: ordinalResolver,
		  ) {
		_meta.setFlatMapFunction(_flatMapFunction);
	}

	/// Metadata for the translations of <en>.
	final TranslationMetadata<AppLocale, Translations> _meta;
	@override TranslationMetadata<AppLocale, Translations> get $meta => _meta;

	/// Access flat map
	dynamic operator[](String key) => _meta.getTranslation(key);

	late final Translations _root = this; // ignore: unused_field

	Translations $copyWith({TranslationMetadata<AppLocale, Translations>? meta}) => Translations(meta: meta ?? this.$meta);

	// Translations

	/// en: 'Laravel Dart Catalog'
	String get appName => 'Laravel Dart Catalog';

	/// en: 'العربية'
	String get language => 'العربية';

	/// en: 'Sign in'
	String get signIn => 'Sign in';

	/// en: 'Sign out'
	String get signOut => 'Sign out';

	/// en: 'Email address'
	String get email => 'Email address';

	/// en: 'Password'
	String get password => 'Password';

	/// en: 'Your catalog, connected.'
	String get loginTitle => 'Your catalog, connected.';

	/// en: 'Sign in with an account created on your Laravel Dart API.'
	String get loginSubtitle => 'Sign in with an account created on your Laravel Dart API.';

	/// en: 'Checking your session…'
	String get sessionRestoring => 'Checking your session…';

	/// en: 'Enter your email address.'
	String get emailRequired => 'Enter your email address.';

	/// en: 'Enter a valid email address.'
	String get emailInvalid => 'Enter a valid email address.';

	/// en: 'Enter your password.'
	String get passwordRequired => 'Enter your password.';

	/// en: 'Products'
	String get catalog => 'Products';

	/// en: 'Browse the shared catalog. Server policies control every change.'
	String get catalogSubtitle => 'Browse the shared catalog. Server policies control every change.';

	/// en: 'New product'
	String get newProduct => 'New product';

	/// en: 'Edit product'
	String get editProduct => 'Edit product';

	/// en: 'Product name'
	String get productName => 'Product name';

	/// en: 'SKU'
	String get sku => 'SKU';

	/// en: 'Category'
	String get category => 'Category';

	/// en: 'Uncategorized'
	String get uncategorized => 'Uncategorized';

	/// en: 'Save'
	String get save => 'Save';

	/// en: 'Cancel'
	String get cancel => 'Cancel';

	/// en: 'Delete'
	String get delete => 'Delete';

	/// en: 'Edit'
	String get edit => 'Edit';

	/// en: 'Refresh'
	String get refresh => 'Refresh';

	/// en: 'Try again'
	String get retry => 'Try again';

	/// en: 'Loading…'
	String get loading => 'Loading…';

	/// en: 'Saving…'
	String get saving => 'Saving…';

	/// en: 'Previous page'
	String get previous => 'Previous page';

	/// en: 'Next page'
	String get next => 'Next page';

	/// en: 'Page $page of $pages · $total products'
	String pageOf({required Object page, required Object pages, required Object total}) => 'Page ${page} of ${pages} · ${total} products';

	/// en: 'Your catalog is empty'
	String get emptyTitle => 'Your catalog is empty';

	/// en: 'An administrator can create the first product.'
	String get emptyBody => 'An administrator can create the first product.';

	/// en: 'We could not load the catalog'
	String get errorTitle => 'We could not load the catalog';

	/// en: 'Read-only access. An administrator can manage products.'
	String get permissionNotice => 'Read-only access. An administrator can manage products.';

	/// en: 'Enter a name between 1 and 200 characters.'
	String get nameRequired => 'Enter a name between 1 and 200 characters.';

	/// en: 'Enter an SKU between 1 and 64 characters.'
	String get skuRequired => 'Enter an SKU between 1 and 64 characters.';

	/// en: 'SKU is fixed after creation. This API updates product names only.'
	String get skuImmutable => 'SKU is fixed after creation. This API updates product names only.';

	/// en: 'Delete this product?'
	String get deleteTitle => 'Delete this product?';

	/// en: 'This removes $name from the shared catalog.'
	String deleteBody({required Object name}) => 'This removes ${name} from the shared catalog.';

	/// en: 'Product saved.'
	String get saved => 'Product saved.';

	/// en: 'Product deleted.'
	String get deleted => 'Product deleted.';

	/// en: 'Close'
	String get close => 'Close';

	/// en: 'Use Tab to move between fields and Enter to submit.'
	String get keyboardHint => 'Use Tab to move between fields and Enter to submit.';

	/// en: 'Your session expired. Sign in again.'
	String get sessionExpired => 'Your session expired. Sign in again.';

	/// en: 'The email or password was not accepted.'
	String get invalidCredentials => 'The email or password was not accepted.';

	/// en: 'Your account is not allowed to perform this action.'
	String get forbidden => 'Your account is not allowed to perform this action.';

	/// en: 'The API could not be reached. Check your connection and try again.'
	String get networkError => 'The API could not be reached. Check your connection and try again.';

	/// en: 'Check the submitted fields and try again.'
	String get validationError => 'Check the submitted fields and try again.';

	/// en: 'This SKU is already in use. Choose another SKU.'
	String get conflictError => 'This SKU is already in use. Choose another SKU.';

	/// en: 'This product no longer exists. Refresh the catalog.'
	String get notFoundError => 'This product no longer exists. Refresh the catalog.';

	/// en: 'Too many attempts. Wait a moment before trying again.'
	String get rateLimited => 'Too many attempts. Wait a moment before trying again.';

	/// en: 'Your secure session is unavailable. Unlock your device and reopen this application.'
	String get storageError => 'Your secure session is unavailable. Unlock your device and reopen this application.';

	/// en: 'The server could not complete the request. Try again.'
	String get serverError => 'The server could not complete the request. Try again.';

	/// en: 'The request could not be completed. Try again.'
	String get unknownError => 'The request could not be completed. Try again.';

	/// en: 'You are signed out on this device; server revocation could not be confirmed.'
	String get localLogout => 'You are signed out on this device; server revocation could not be confirmed.';

	/// en: 'Web sign-in lasts only while this page is open.'
	String get webSessionNotice => 'Web sign-in lasts only while this page is open.';

	/// en: 'Set a valid API_BASE_URL before starting this application.'
	String get configurationError => 'Set a valid API_BASE_URL before starting this application.';

	/// en: 'Saved sign-in data may remain on this device. Unlock it, reopen the app, and sign out again.'
	String get logoutStorageError => 'Saved sign-in data may remain on this device. Unlock it, reopen the app, and sign out again.';

	/// en: 'Show password'
	String get showPassword => 'Show password';

	/// en: 'Hide password'
	String get hidePassword => 'Hide password';
}

/// The flat map containing all translations for locale <en>.
/// Only for edge cases! For simple maps, use the map function of this library.
///
/// The Dart AOT compiler has issues with very large switch statements,
/// so the map is split into smaller functions (512 entries each).
extension on Translations {
	dynamic _flatMapFunction(String path) {
		return switch (path) {
			'appName' => 'Laravel Dart Catalog',
			'language' => 'العربية',
			'signIn' => 'Sign in',
			'signOut' => 'Sign out',
			'email' => 'Email address',
			'password' => 'Password',
			'loginTitle' => 'Your catalog, connected.',
			'loginSubtitle' => 'Sign in with an account created on your Laravel Dart API.',
			'sessionRestoring' => 'Checking your session…',
			'emailRequired' => 'Enter your email address.',
			'emailInvalid' => 'Enter a valid email address.',
			'passwordRequired' => 'Enter your password.',
			'catalog' => 'Products',
			'catalogSubtitle' => 'Browse the shared catalog. Server policies control every change.',
			'newProduct' => 'New product',
			'editProduct' => 'Edit product',
			'productName' => 'Product name',
			'sku' => 'SKU',
			'category' => 'Category',
			'uncategorized' => 'Uncategorized',
			'save' => 'Save',
			'cancel' => 'Cancel',
			'delete' => 'Delete',
			'edit' => 'Edit',
			'refresh' => 'Refresh',
			'retry' => 'Try again',
			'loading' => 'Loading…',
			'saving' => 'Saving…',
			'previous' => 'Previous page',
			'next' => 'Next page',
			'pageOf' => ({required Object page, required Object pages, required Object total}) => 'Page ${page} of ${pages} · ${total} products',
			'emptyTitle' => 'Your catalog is empty',
			'emptyBody' => 'An administrator can create the first product.',
			'errorTitle' => 'We could not load the catalog',
			'permissionNotice' => 'Read-only access. An administrator can manage products.',
			'nameRequired' => 'Enter a name between 1 and 200 characters.',
			'skuRequired' => 'Enter an SKU between 1 and 64 characters.',
			'skuImmutable' => 'SKU is fixed after creation. This API updates product names only.',
			'deleteTitle' => 'Delete this product?',
			'deleteBody' => ({required Object name}) => 'This removes ${name} from the shared catalog.',
			'saved' => 'Product saved.',
			'deleted' => 'Product deleted.',
			'close' => 'Close',
			'keyboardHint' => 'Use Tab to move between fields and Enter to submit.',
			'sessionExpired' => 'Your session expired. Sign in again.',
			'invalidCredentials' => 'The email or password was not accepted.',
			'forbidden' => 'Your account is not allowed to perform this action.',
			'networkError' => 'The API could not be reached. Check your connection and try again.',
			'validationError' => 'Check the submitted fields and try again.',
			'conflictError' => 'This SKU is already in use. Choose another SKU.',
			'notFoundError' => 'This product no longer exists. Refresh the catalog.',
			'rateLimited' => 'Too many attempts. Wait a moment before trying again.',
			'storageError' => 'Your secure session is unavailable. Unlock your device and reopen this application.',
			'serverError' => 'The server could not complete the request. Try again.',
			'unknownError' => 'The request could not be completed. Try again.',
			'localLogout' => 'You are signed out on this device; server revocation could not be confirmed.',
			'webSessionNotice' => 'Web sign-in lasts only while this page is open.',
			'configurationError' => 'Set a valid API_BASE_URL before starting this application.',
			'logoutStorageError' => 'Saved sign-in data may remain on this device. Unlock it, reopen the app, and sign out again.',
			'showPassword' => 'Show password',
			'hidePassword' => 'Hide password',
			_ => null,
		};
	}
}
