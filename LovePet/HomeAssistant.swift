import CryptoKit
import Foundation
import Network
import Observation
import Security

struct ConnectionToken: Codable {
  let access: String
  var refresh: String?
  var client: String?
  var expires: Date?
}
enum HomeKeys {
  static let service = "app.lovepet.care.homeassistant"
  static func query(_ server: URL) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: server.absoluteString,
    ]
  }
  static func read(_ server: URL) throws -> ConnectionToken {
    var q = query(server)
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { throw CareError("请在本机重新连接 Home Assistant。") }
    return try JSONDecoder().decode(ConnectionToken.self, from: data)
  }
  static func write(_ token: ConnectionToken, server: URL) throws {
    let data = try JSONEncoder().encode(token)
    let attrs: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let q = query(server)
    var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(q.merging(attrs) { _, b in b } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw CareError("钥匙串未能保存设备授权。") }
  }
  static func remove(_ server: URL) { SecItemDelete(query(server) as CFDictionary) }
}
final class SameOriginSession: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    guard let from = task.originalRequest?.url, let to = request.url, from.scheme == to.scheme,
      from.host == to.host, from.port == to.port
    else {
      completionHandler(nil)
      return
    }
    completionHandler(request)
  }
}

enum HomeAPI {
  static let session = URLSession(
    configuration: .ephemeral, delegate: SameOriginSession(), delegateQueue: nil)
  static func origin(_ input: String) throws -> URL {
    guard var c = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
      c.scheme == "https", c.host != nil, c.user == nil, c.password == nil
    else { throw CareError("请输入 HTTPS 的 HA 地址或设备页链接。") }
    c.path = ""
    c.query = nil
    c.fragment = nil
    guard let url = c.url else { throw CareError("无法识别 HA 地址。") }
    return url
  }
  static func fetch(_ req: URLRequest) async throws -> Data {
    let (data, response) = try await session.data(for: req)
    guard let http = response as? HTTPURLResponse else { throw CareError("未收到 HA 响应。") }
    if http.statusCode == 401 { throw CareError("家庭平台授权已失效，请重新连接。") }
    guard (200..<300).contains(http.statusCode) else {
      throw CareError("HA 返回 \(http.statusCode)，请检查权限和历史记录设置。")
    }
    return data
  }
  static func token(_ server: URL, fields: [String: String], previous: ConnectionToken? = nil)
    async throws -> ConnectionToken
  {
    var req = URLRequest(url: server.appendingPathComponent("auth/token"))
    req.httpMethod = "POST"
    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    var c = URLComponents()
    c.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
    req.httpBody = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(
      using: .utf8)
    let bytes = try await fetch(req)
    guard let json = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
      let access = json["access_token"] as? String
    else { throw CareError("HA 未返回有效授权。") }
    return ConnectionToken(
      access: access, refresh: json["refresh_token"] as? String ?? previous?.refresh,
      client: fields["client_id"],
      expires: Date().addingTimeInterval(json["expires_in"] as? Double ?? 1800))
  }
  static func access(_ server: URL) async throws -> String {
    let current = try HomeKeys.read(server)
    guard let expiry = current.expires, expiry < Date().addingTimeInterval(60),
      let refresh = current.refresh, let client = current.client
    else { return current.access }
    let value = try await token(
      server,
      fields: ["grant_type": "refresh_token", "refresh_token": refresh, "client_id": client],
      previous: current)
    try Task.checkCancellation()
    guard (try? HomeKeys.read(server).refresh) == refresh else { throw CareError("设备授权已更改。") }
    try HomeKeys.write(value, server: server)
    return value.access
  }
  static func stateRows(_ f: Feeder, from: Date, to: Date) async throws -> [[String: Any]] {
    let stamp = ISO8601DateFormatter()
    var c = URLComponents(
      url: f.server.appendingPathComponent("api/history/period/" + stamp.string(from: from)),
      resolvingAgainstBaseURL: false)!
    c.queryItems = [
      URLQueryItem(name: "filter_entity_id", value: f.entity),
      URLQueryItem(name: "end_time", value: stamp.string(from: to)),
      URLQueryItem(name: "skip_initial_state", value: "1"),
      URLQueryItem(name: "significant_changes_only", value: "0"),
    ]
    var req = URLRequest(url: c.url!)
    req.setValue("Bearer " + (try await access(f.server)), forHTTPHeaderField: "Authorization")
    let data = try await fetch(req)
    guard let groups = try JSONSerialization.jsonObject(with: data) as? [[[String: Any]]] else {
      throw CareError("无法读取设备历史。")
    }
    return groups.flatMap { $0 }.filter { $0["entity_id"] as? String == f.entity }
  }
  static func socket(_ server: URL) async throws -> URLSessionWebSocketTask {
    var c = URLComponents(url: server, resolvingAgainstBaseURL: false)!
    c.scheme = "wss"
    c.path = "/api/websocket"
    let key = try await access(server)
    let ws = session.webSocketTask(with: c.url!)
    ws.resume()
    do {
      guard try await receive(ws)["type"] as? String == "auth_required" else {
        throw CareError("HA 握手失败。")
      }
      try await send(["type": "auth", "access_token": key], ws)
      guard try await receive(ws)["type"] as? String == "auth_ok" else {
        throw CareError("设备授权失效，请重新连接。")
      }
      return ws
    } catch {
      ws.cancel(with: .goingAway, reason: nil)
      throw error
    }
  }
  static func send(_ obj: [String: Any], _ ws: URLSessionWebSocketTask) async throws {
    let data = try JSONSerialization.data(withJSONObject: obj)
    try await ws.send(.string(String(decoding: data, as: UTF8.self)))
  }
  static func receive(_ ws: URLSessionWebSocketTask) async throws -> [String: Any] {
    let message = try await ws.receive()
    let data: Data
    switch message {
    case .data(let value): data = value
    case .string(let value): data = Data(value.utf8)
    @unknown default: throw CareError("未知的 HA 消息。")
    }
    guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw CareError("无法读取 HA 消息。")
    }
    return value
  }
  static func entities(_ server: URL, device: String) async throws -> [String] {
    let ws = try await socket(server)
    defer { ws.cancel(with: .normalClosure, reason: nil) }
    try await send(["id": 1, "type": "config/entity_registry/list"], ws)
    let response = try await receive(ws)
    guard let list = response["result"] as? [[String: Any]] else {
      throw CareError("请手动填写有读取权限的实体 ID。")
    }
    return list.filter { $0["device_id"] as? String == device }.compactMap {
      $0["entity_id"] as? String
    }.sorted()
  }
}

@Observable @MainActor final class HomeLogin {
  var loginURL: URL?
  var error: String?
  var connected = false
  private var listener: NWListener?
  private var generation = UUID()
  private var state = ""
  private var verifier = ""
  private var client = ""
  private var server: URL?
  func begin(_ origin: URL) {
    cancel()
    server = origin
    connected = false
    error = nil
    state = UUID().uuidString
    verifier = UUID().uuidString + UUID().uuidString
    let identity = generation
    do {
      let params = NWParameters.tcp
      params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
      let listener = try NWListener(using: params)
      self.listener = listener
      listener.stateUpdateHandler = { [weak self] status in
        Task { @MainActor in
          guard let self, self.generation == identity else { return }
          switch status {
          case .ready:
            guard let port = listener.port else { return }
            self.client = "http://127.0.0.1:\(port.rawValue)/"
            var c = URLComponents(
              url: origin.appendingPathComponent("auth/authorize"), resolvingAgainstBaseURL: false)!
            let hash = Data(SHA256.hash(data: Data(self.verifier.utf8))).base64EncodedString()
              .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
              .replacingOccurrences(of: "=", with: "")
            c.queryItems = [
              "client_id": self.client, "redirect_uri": self.client + "callback",
              "state": self.state,
              "code_challenge": hash, "code_challenge_method": "S256",
            ].map { URLQueryItem(name: $0.key, value: $0.value) }
            self.loginURL = c.url
          case .failed(let failure):
            self.error = failure.localizedDescription
            self.cancel()
          default: break
          }
        }
      }
      listener.newConnectionHandler = { [weak self] connection in
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) {
          [weak self] content, _, _, _ in
          let req = content.flatMap { String(data: $0, encoding: .utf8) } ?? ""
          let path =
            req.components(separatedBy: "\r\n").first?.split(separator: " ").dropFirst().first.map(
              String.init) ?? ""
          let page =
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n请返回爱宠记查看连接状态。"
          connection.send(
            content: Data(page.utf8), completion: .contentProcessed { _ in connection.cancel() })
          Task { @MainActor in await self?.finish(path, identity: identity) }
        }
      }
      listener.start(queue: .main)
    } catch { self.error = error.localizedDescription }
  }
  func cancel() {
    generation = UUID()
    listener?.cancel()
    listener = nil
    loginURL = nil
  }
  private func finish(_ path: String, identity: UUID) async {
    guard generation == identity, let server, let c = URLComponents(string: path),
      c.path == "/callback",
      c.queryItems?.first(where: { $0.name == "state" })?.value == state
    else { return }
    guard let code = c.queryItems?.first(where: { $0.name == "code" })?.value else {
      cancel()
      error = "家庭平台登录已取消。"
      return
    }
    listener?.cancel()
    listener = nil
    do {
      let result = try await HomeAPI.token(
        server,
        fields: [
          "grant_type": "authorization_code", "client_id": client, "code": code,
          "code_verifier": verifier,
        ])
      guard identity == generation else { return }
      try HomeKeys.write(result, server: server)
      connected = true
    } catch { self.error = error.localizedDescription }
    loginURL = nil
  }
}
