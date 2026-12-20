import Foundation

/// The subset emitted by OpenIoT's MessagePack HTTP API. Only string map
/// keys are supported. Binary values are skipped, never interpreted as text.
enum WireValue {
  case null, binary
  case bool(Bool)
  case int(Int)
  case number(Double)
  case text(String)
  case array([WireValue])
  case object([String: WireValue])

  var object: [String: WireValue]? {
    if case .object(let v) = self { return v }
    return nil
  }
  var text: String? {
    if case .text(let v) = self { return v }
    return nil
  }
  var bool: Bool? {
    if case .bool(let v) = self { return v }
    return nil
  }
  var int: Int? {
    if case .int(let v) = self { return v }
    return nil
  }
  var number: Double? {
    switch self {
    case .int(let v): return Double(v)
    case .number(let v): return v
    default: return nil
    }
  }
}

/// Bounded parser for an untrusted LAN response. Do not allocate from a
/// length prefix before checking it against the input and the work budget.
struct MessagePack {
  private let bytes: [UInt8]
  private var position = 0
  private var remainingNodes = 4_096

  static func decode(_ data: Data) throws -> WireValue {
    guard data.count <= 65_536 else { throw AirDecodingError.malformed }
    var reader = MessagePack(bytes: Array(data))
    let result = try reader.read(depth: 0)
    guard reader.position == reader.bytes.count else { throw AirDecodingError.malformed }
    return result
  }

  private mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
    guard n <= bytes.count - position else { throw AirDecodingError.malformed }
    defer { position += n }
    return bytes[position..<(position + n)]
  }

  private mutating func uint<T: FixedWidthInteger & UnsignedInteger>(_ type: T.Type) throws -> T {
    try take(MemoryLayout<T>.size).reduce(0) { ($0 << 8) | T($1) }
  }

  private mutating func string(_ length: Int) throws -> WireValue {
    guard let text = String(bytes: try take(length), encoding: .utf8) else {
      throw AirDecodingError.malformed
    }
    return .text(text)
  }

  private mutating func object(_ count: Int, _ depth: Int) throws -> WireValue {
    guard count <= remainingNodes / 2 else { throw AirDecodingError.malformed }
    var items: [String: WireValue] = [:]
    for _ in 0..<count {
      guard let key = try read(depth: depth + 1).text, items[key] == nil else {
        throw AirDecodingError.malformed
      }
      items[key] = try read(depth: depth + 1)
    }
    return .object(items)
  }

  private mutating func array(_ count: Int, _ depth: Int) throws -> WireValue {
    guard count <= remainingNodes else { throw AirDecodingError.malformed }
    var items: [WireValue] = []
    for _ in 0..<count { items.append(try read(depth: depth + 1)) }
    return .array(items)
  }

  private mutating func read(depth: Int) throws -> WireValue {
    guard depth <= 16, remainingNodes > 0 else { throw AirDecodingError.malformed }
    remainingNodes -= 1
    let tag = try uint(UInt8.self)
    switch tag {
    case 0x00...0x7f: return .int(Int(tag))
    case 0x80...0x8f: return try object(Int(tag & 15), depth)
    case 0x90...0x9f: return try array(Int(tag & 15), depth)
    case 0xa0...0xbf: return try string(Int(tag & 31))
    case 0xc0: return .null
    case 0xc2, 0xc3: return .bool(tag == 0xc3)
    case 0xc4:
      _ = try take(Int(uint(UInt8.self)))
      return .binary
    case 0xc5:
      _ = try take(Int(uint(UInt16.self)))
      return .binary
    case 0xc6:
      _ = try take(Int(uint(UInt32.self)))
      return .binary
    case 0xca: return .number(Double(Float(bitPattern: try uint(UInt32.self))))
    case 0xcb: return .number(Double(bitPattern: try uint(UInt64.self)))
    case 0xcc: return .int(Int(try uint(UInt8.self)))
    case 0xcd: return .int(Int(try uint(UInt16.self)))
    case 0xce: return .int(Int(try uint(UInt32.self)))
    case 0xcf:
      guard let value = Int(exactly: try uint(UInt64.self)) else {
        throw AirDecodingError.malformed
      }
      return .int(value)
    case 0xd0: return .int(Int(Int8(bitPattern: try uint(UInt8.self))))
    case 0xd1: return .int(Int(Int16(bitPattern: try uint(UInt16.self))))
    case 0xd2: return .int(Int(Int32(bitPattern: try uint(UInt32.self))))
    case 0xd3: return .int(Int(Int64(bitPattern: try uint(UInt64.self))))
    case 0xd9: return try string(Int(uint(UInt8.self)))
    case 0xda: return try string(Int(uint(UInt16.self)))
    case 0xdb: return try string(Int(uint(UInt32.self)))
    case 0xdc: return try array(Int(uint(UInt16.self)), depth)
    case 0xdd: return try array(Int(uint(UInt32.self)), depth)
    case 0xde: return try object(Int(uint(UInt16.self)), depth)
    case 0xdf: return try object(Int(uint(UInt32.self)), depth)
    case 0xe0...0xff: return .int(Int(Int8(bitPattern: tag)))
    default: throw AirDecodingError.malformed
    }
  }
}
