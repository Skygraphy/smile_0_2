/// Builds installed directly on our own devices (not from the Play Store)
/// are marked with "(Test)" so they can be told apart from the store version.
/// Set with --dart-define=SMILE_DEVICE_BUILD=true; store builds leave it out.
/// Display only: the version reported to the server stays unchanged.
const bool kDeviceBuild = bool.fromEnvironment('SMILE_DEVICE_BUILD');

String displayVersion(String version) =>
    kDeviceBuild && version.isNotEmpty ? '$version (Test)' : version;
