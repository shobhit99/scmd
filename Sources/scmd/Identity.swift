import Foundation

/// Makes macOS check scmd's own permissions, not those of the app it was
/// started from.
///
/// Otherwise the terminal answers for scmd, and a terminal built without the
/// Apple Events entitlement (Conductor, for one) can't be given Automation:
/// macOS refuses at once, without asking the person.
enum Identity {
    private static let marker = "SCMD_OWN_IDENTITY"

    /// Restarts scmd in place, with the same process id, arguments and
    /// terminal. Returns only if it already did, or can't.
    static func adopt() {
        guard getenv(marker) == nil else {
            unsetenv(marker)
            return
        }
        typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        let defaultScope = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(defaultScope, "responsibility_spawnattrs_setdisclaim"),
              let path = Bundle.main.executablePath else { return }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC)) == 0,
              unsafeBitCast(symbol, to: Disclaim.self)(&attributes, 1) == 0 else { return }
        setenv(marker, "1", 1)
        posix_spawn(nil, path, nil, &attributes, CommandLine.unsafeArgv, environ)
        unsetenv(marker)
    }
}
