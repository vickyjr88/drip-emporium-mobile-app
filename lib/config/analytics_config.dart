/// Google Analytics 4 measurement ID for the Drip Emporium property.
///
/// Override at build time with
/// `--dart-define=GA_MEASUREMENT_ID=G-XXXXXXXX` or set it to `disabled`
/// to stop collection without removing the call sites.
class AnalyticsConfig {
  AnalyticsConfig._();

  static const String measurementId = String.fromEnvironment(
    'GA_MEASUREMENT_ID',
    defaultValue: 'G-0K7239BRD6',
  );
}
