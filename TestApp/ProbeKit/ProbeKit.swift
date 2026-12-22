import Foundation

/// Lives in an embedded framework, so calling it proves the framework was sealed and loaded.
public enum ProbeKit {
    public static func greeting() -> String { "ProbeKit 1.0 loaded" }
}
