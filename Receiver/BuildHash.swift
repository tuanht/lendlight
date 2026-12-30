import Foundation
import Security

/// The hash of this very build, from its code signature. launchd starts only the build that it knows.
let buildHash: String? = {
    var code: SecCode?, file: SecStaticCode?, found: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
          SecCodeCopySigningInformation(file, [], &found) == errSecSuccess,
          let hash = (found as? [CFString: Any])?[kSecCodeInfoUnique] as? Data else { return nil }
    return hash.map { String(format: "%02x", $0) }.joined()
}()
