/// The app's own pictures.
class AppAssets {
  AppAssets._();

  /// In an app that uses this package, as the Windows app does, they are in
  /// `packages/digital_munshi/assets/images`.
  static String folder = 'assets/images';

  static String get logo => '$folder/logo.svg';
  static String get googleLogo => '$folder/google_g.svg';
}
