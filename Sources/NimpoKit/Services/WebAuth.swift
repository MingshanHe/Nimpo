import AuthenticationServices
import CryptoKit
import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Google 登录：在系统的网页登录窗口里完成，回调地址 nimpo://login-callback。
@MainActor
enum WebAuth {
    final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            #if os(iOS)
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
            #else
            return NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? ASPresentationAnchor()
            #endif
        }
    }

    static var current: ASWebAuthenticationSession?
    static let anchor = Anchor()

    static func start(url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let callback { c.resume(returning: callback) } else { c.resume(throwing: error ?? URLError(.cancelled)) }
            }
            s.presentationContextProvider = anchor
            s.prefersEphemeralWebBrowserSession = false
            current = s
            if !s.start() { c.resume(throwing: URLError(.cannotLoadFromNetwork)) }
        }
    }
}

/// 「通过 Apple 登录」用的一次性随机串：原文交给 Supabase，SHA-256 交给 Apple，防止凭证被重放。
enum AppleNonce {
    static func random(length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var g = SystemRandomNumberGenerator()   // 苹果平台上是密码学安全的随机数
        return String((0..<length).map { _ in chars.randomElement(using: &g)! })
    }

    static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
