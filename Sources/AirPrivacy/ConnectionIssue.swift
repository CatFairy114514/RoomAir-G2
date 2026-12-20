import Foundation
import Network

public enum ConnectionIssue: LocalizedError, Equatable, Sendable {
  case localNetworkDenied, unauthorized, busy, timedOut, offline, identityChanged, invalidResponse

  public static func from(statusCode: Int) -> Self? {
    switch statusCode {
    case 200: return nil
    case 401, 403: return .unauthorized
    case 429, 503: return .busy
    case 408, 504: return .timedOut
    default: return .invalidResponse
    }
  }

  public static func from(error: Error, reason: NWPath.UnsatisfiedReason? = nil) -> Self {
    if let issue = error as? ConnectionIssue { return issue }
    if reason == .localNetworkDenied { return .localNetworkDenied }
    if let error = error as? URLError {
      switch error.code {
      case .userAuthenticationRequired, .userCancelledAuthentication: return .unauthorized
      case .timedOut: return .timedOut
      case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost,
        .cannotFindHost, .dnsLookupFailed:
        return .offline
      default: break
      }
    }
    return .invalidResponse
  }

  public var message: String {
    switch self {
    case .localNetworkDenied: return "请在系统设置的「隐私与安全性 → 本地网络」中允许访问后重试。"
    case .unauthorized: return "设备认证失败，请检查管理密码。"
    case .busy: return "设备正忙，稍后自动重试。"
    case .timedOut: return "读取超时，稍后自动重试。"
    case .offline: return "连接中断，请检查 Wi-Fi、设备地址及本地网络权限。"
    case .identityChanged: return "设备身份已变化，请重新核对设备。"
    case .invalidResponse: return "响应格式异常，请核对固件版本和设备地址。"
    }
  }

  public var errorDescription: String? { message }

  public var canRecheckAfterNetworkChange: Bool {
    switch self {
    case .offline, .timedOut, .busy, .invalidResponse, .identityChanged: return true
    case .localNetworkDenied, .unauthorized: return false
    }
  }

  public func retryDelay(attempt: Int) -> TimeInterval? {
    switch self {
    case .busy, .timedOut, .offline: return [5, 10, 20, 30][min(4, max(1, attempt)) - 1]
    default: return nil
    }
  }
}
