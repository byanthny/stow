import StowExtensionSDK

/// The modules Stow is built with, besides GitHub, in the order Settings and the board list them. To add one, put its
/// file in this folder and name it here; docs/modules.md has the steps.
public enum BuiltInModules {
    public static let all: [any StowModule] = [
        SyntheticModule()
    ]
}
