import Foundation

public enum Metric: String, CaseIterable, Sendable {
  case temperature, humidity, co2, pm25, pm10, tvoc, formaldehyde

  public var unit: String {
    switch self {
    case .temperature: return "°C"
    case .humidity: return "%RH"
    case .co2: return "ppm"
    case .pm25, .pm10: return "µg/m³"
    case .tvoc: return "ppb"
    case .formaldehyde: return "mg/m³"
    }
  }

  var wireUnit: String { self == .humidity ? "%" : unit }
}

public struct DeviceInfo: Equatable, Sendable {
  public let deviceID, hardwareModel, version, variant: String
  public let authRequired: Bool
}

public struct Reading: Equatable, Sendable {
  public let value: Double?
  public let ageMS, maxAgeMS: Int?
  public let valid, received: Bool
}

public struct Snapshot: Equatable, Sendable {
  public let deviceID, hardwareModel, version: String
  public let readings: [Metric: Reading]
  public let rssi: Int?
  public let uptimeMS, warmupSeconds: Int
  public let formaldehydePresent: Bool
}

public enum AirDecodingError: Error, Equatable, LocalizedError {
  case malformed, unsupportedDevice, unsupportedProtocol, unauthorized, busy, rejected

  public var errorDescription: String? {
    switch self {
    case .malformed: return "设备响应损坏或缺少必要字段。"
    case .unsupportedDevice: return "设备身份与大金 G2 普通版不符。"
    case .unsupportedProtocol: return "设备协议不兼容，请核对固件版本。"
    case .unauthorized: return "设备认证失败，请检查管理密码。"
    case .busy: return "设备繁忙，请稍后重试。"
    case .rejected: return "设备未接受读取请求。"
    }
  }
}

public enum AirDecoder {
  private typealias Object = [String: WireValue]

  private static func envelope(_ data: Data) throws -> Object {
    guard let root = try MessagePack.decode(data).object, let code = root["code"]?.text else {
      throw AirDecodingError.malformed
    }
    switch code {
    case "ok":
      guard let data = root["data"]?.object else { throw AirDecodingError.malformed }
      return data
    case "unauthorized": throw AirDecodingError.unauthorized
    case "busy": throw AirDecodingError.busy
    case "unsupported": throw AirDecodingError.unsupportedProtocol
    default: throw AirDecodingError.rejected
    }
  }

  private static func identity(_ fields: Object) throws -> (String, String, String) {
    guard let id = fields["device_id"]?.text, id.utf8.count == 12,
      id.allSatisfy({ $0.isASCII && $0.isHexDigit }),
      let model = fields["hardware_model"]?.text, let version = fields["version"]?.text,
      !version.isEmpty, version.utf8.count <= 64
    else { throw AirDecodingError.malformed }
    guard fields["model"]?.text == "daikin", ["BRY88AX151K", "BRY88AB151K"].contains(model),
      fields["firmware_variant"]?.text == "full"
    else { throw AirDecodingError.unsupportedDevice }
    return (id.lowercased(), model, version)
  }

  public static func info(_ data: Data) throws -> DeviceInfo {
    let fields = try envelope(data)
    let (id, model, version) = try identity(fields)
    guard fields["api_version"]?.int == 1, fields["wire_version"]?.int == 1,
      fields["default_wire_format"]?.text == "msgpack"
    else {
      throw AirDecodingError.unsupportedProtocol
    }
    guard let auth = fields["auth_required"]?.bool else { throw AirDecodingError.malformed }
    return DeviceInfo(
      deviceID: id, hardwareModel: model, version: version, variant: "full", authRequired: auth)
  }

  private static func milliseconds(_ value: WireValue?) -> Int? {
    guard let n = value?.int, UInt32(exactly: n) != nil else { return nil }
    return n
  }

  private static func reading(_ field: WireValue, for metric: Metric) -> Reading {
    let item = field.object ?? [:]
    let received = item["received"]?.bool == true
    let age = received ? milliseconds(item["age_ms"]) : nil
    let ttl = milliseconds(item["max_age_ms"])
    let value = item["value"]?.number
    let ageUnknown: Bool
    switch item["age_ms"] {
    case nil, .null: ageUnknown = true
    default: ageUnknown = false
    }
    // G2 v1.0.0 uses a strict upper bound of 20 s unless the PM
    // module publishes an override. Missing age is distinct from zero.
    let fresh = (ageUnknown || age != nil) && (age ?? 0) < (ttl ?? 20_000)
    let valid =
      received && item["valid"]?.bool == true && value?.isFinite == true
      && fresh && (item["max_age_ms"] == nil || ttl != nil)
      && item["unit"]?.text == metric.wireUnit
    return Reading(
      value: valid ? value : nil, ageMS: age, maxAgeMS: ttl, valid: valid, received: received)
  }

  public static func status(_ data: Data) throws -> Snapshot {
    let fields = try envelope(data)
    let (id, model, version) = try identity(fields)
    guard let uptime = milliseconds(fields["snapshot_uptime_ms"]),
      let sensors = fields["sensors"]?.object
    else { throw AirDecodingError.malformed }
    var readings: [Metric: Reading] = [:]
    for metric in Metric.allCases {
      if let field = sensors[metric.rawValue] {
        readings[metric] = reading(field, for: metric)
      }
    }
    guard !readings.isEmpty else { throw AirDecodingError.malformed }
    return Snapshot(
      deviceID: id, hardwareModel: model, version: version, readings: readings,
      rssi: fields["rssi"]?.int, uptimeMS: uptime,
      warmupSeconds: max(0, fields["co2_warmup_seconds_remaining"]?.int ?? 0),
      formaldehydePresent: fields["formaldehyde_present"]?.bool ?? (readings[.formaldehyde] != nil))
  }
}
