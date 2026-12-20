import Foundation
import LocalAuthentication
import Security

/// Keep secrets in the local Mac keychain. Always scope requests by service and
/// verified device ID, never by a reassignable LAN address.
public struct DeviceKeychain: Sendable {
  private let service: String
  public init() { service = "local.roomair.g2.management" }
  init(service: String) { self.service = service }

  public enum Failure: LocalizedError, Equatable {
    case invalidIdentity
    case system(OSStatus)
    case invalidValue

    public var errorDescription: String? {
      switch self {
      case .invalidIdentity: return "请先核对设备身份。"
      case .system(let status): return "无法访问本机钥匙串（\(status)）。"
      case .invalidValue: return "密码数据无效，请重新输入。"
      }
    }
  }

  private func query(_ id: String) throws -> [String: Any] {
    guard id.utf8.count == 12, id.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
      throw Failure.invalidIdentity
    }
    let context = LAContext()
    context.interactionNotAllowed = true
    return [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: id.lowercased(),
      kSecUseAuthenticationContext as String: context,
    ]
  }

  public func save(_ password: String, deviceID: String) throws {
    guard !password.isEmpty else { throw Failure.invalidValue }
    let match = try query(deviceID)
    let data = Data(password.utf8)
    var item = match
    item[kSecValueData as String] = data
    var status = SecItemAdd(item as CFDictionary, nil)
    if status == errSecDuplicateItem {
      status = SecItemUpdate(match as CFDictionary, [kSecValueData: data] as CFDictionary)
    }
    guard status == errSecSuccess else { throw Failure.system(status) }
  }

  public func load(deviceID: String) throws -> String? {
    var match = try query(deviceID)
    match[kSecReturnData as String] = true
    match[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(match as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess else { throw Failure.system(status) }
    guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
      throw Failure.invalidValue
    }
    return value
  }

  public func remove(deviceID: String) throws {
    let status = SecItemDelete(try query(deviceID) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw Failure.system(status)
    }
  }
}
