import Foundation
import Network
import SwiftUI
import UIKit
import Darwin

struct LANBridgeMessage: Identifiable, Codable, Equatable {
    let id: UUID
    let fromPC: Bool
    let kind: String      // "text" 或 "packet"
    let title: String
    let content: String
    let timestamp: String
}

/// 纯原生 Network.framework 局域网 HTTP 桥接服务（Windows 浏览器 <-> iPhone 双向传字 / 一键传蓝牙 HEX 数据包）
final class LANBridgeServer: ObservableObject {
    @Published var isRunning = false
    @Published var serverURLText: String = ""
    @Published var statusText: String = "未启动（开启后同一 Wi-Fi 下电脑浏览器直连）"
    @Published var messages: [LANBridgeMessage] = []

    weak var bluetoothManager: BluetoothManager?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "xiaoo.lan.bridge.queue")
    private var activePort: UInt16 = 8088

    func toggle() {
        if isRunning {
            stop()
        } else {
            start()
        }
    }

    func start(port: UInt16 = 8088) {
        stop()
        activePort = port

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            statusText = "端口配置无效"
            return
        }

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let newListener = try NWListener(using: params, on: nwPort)

            newListener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        let ip = Self.wifiIPv4Address() ?? "127.0.0.1"
                        self.serverURLText = "http://\(ip):\(self.activePort)"
                        self.statusText = "运行中 · 请在电脑浏览器打开下方地址"
                    case .failed(let error):
                        self.isRunning = false
                        self.serverURLText = ""
                        self.statusText = "启动失败：\(error.localizedDescription)"
                    case .cancelled:
                        self.isRunning = false
                        self.serverURLText = ""
                        self.statusText = "已停止"
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            newListener.start(queue: queue)
            listener = newListener
            statusText = "正在启动局域网服务..."
        } catch {
            statusText = "无法创建监听：\(error.localizedDescription)"
            isRunning = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        serverURLText = ""
        statusText = "已停止（按需开启，不耗电）"
    }

    func sendFromPhone(text: String, title: String = "来自 iPhone") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let msg = LANBridgeMessage(
            id: UUID(),
            fromPC: false,
            kind: "text",
            title: title,
            content: trimmed,
            timestamp: Self.nowTimeString()
        )
        messages.insert(msg, at: 0)
        if messages.count > 60 {
            messages.removeLast()
        }
    }

    func clearMessages() {
        messages.removeAll()
    }

    deinit {
        listener?.cancel()
    }

    // MARK: - TCP / HTTP 轻量解析

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data, !data.isEmpty {
                accumulated.append(data)
            }

            if let headerRange = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = accumulated.subdata(in: 0..<headerRange.lowerBound)
                let bodyStart = headerRange.upperBound
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                let contentLength = Self.parseContentLength(from: headerText)
                let receivedBodyCount = accumulated.count - bodyStart

                if receivedBodyCount >= contentLength || isComplete {
                    let bodyData = accumulated.subdata(in: bodyStart..<min(accumulated.count, bodyStart + max(0, contentLength)))
                    self.routeHTTPRequest(headerText: headerText, bodyData: bodyData, connection: connection)
                    return
                }
            }

            if isComplete || accumulated.count > 1_048_576 {
                connection.cancel()
                return
            }

            self.receiveHTTPRequest(on: connection, buffer: accumulated)
        }
    }

    private static func parseContentLength(from headerText: String) -> Int {
        for line in headerText.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let value = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(value) ?? 0
            }
        }
        return 0
    }

    private func routeHTTPRequest(headerText: String, bodyData: Data, connection: NWConnection) {
        let firstLine = headerText.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        let method = parts.count > 0 ? String(parts[0]) : "GET"
        let rawPath = parts.count > 1 ? String(parts[1]) : "/"
        let path = rawPath.split(separator: "?").first.map(String.init) ?? "/"

        if method == "OPTIONS" {
            sendHTTPResponse(connection: connection, status: "204 No Content", contentType: "text/plain", body: Data())
            return
        }

        if method == "GET" && path == "/" {
            let htmlData = Data(Self.webPageHTML.utf8)
            sendHTTPResponse(connection: connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: htmlData)
            return
        }

        if method == "GET" && path == "/api/messages" {
            DispatchQueue.main.async {
                let payload = BridgeStateDTO(
                    messages: self.messages,
                    savedPacketsCount: self.bluetoothManager?.savedPackets.count ?? 0
                )
                let json = (try? JSONEncoder().encode(payload)) ?? Data("{\"messages\":[]}".utf8)
                self.sendHTTPResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
            }
            return
        }

        if method == "POST" && path == "/api/text" {
            guard let req = try? JSONDecoder().decode(IncomingTextDTO.self, from: bodyData) else {
                sendJSONError(connection: connection, message: "JSON 格式错误")
                return
            }
            let text = req.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                sendJSONError(connection: connection, message: "内容不能为空")
                return
            }
            DispatchQueue.main.async {
                let msg = LANBridgeMessage(
                    id: UUID(),
                    fromPC: true,
                    kind: "text",
                    title: "来自电脑",
                    content: text,
                    timestamp: Self.nowTimeString()
                )
                self.messages.insert(msg, at: 0)
                if self.messages.count > 60 { self.messages.removeLast() }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                let ok = Data("{\"ok\":true}".utf8)
                self.sendHTTPResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: ok)
            }
            return
        }

        if method == "POST" && path == "/api/packet" {
            guard let req = try? JSONDecoder().decode(IncomingPacketDTO.self, from: bodyData) else {
                sendJSONError(connection: connection, message: "数据包 JSON 格式错误")
                return
            }
            let trimmed = req.payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                sendJSONError(connection: connection, message: "数据包内容不能为空")
                return
            }
            if req.isHex && BLEFormatting.data(fromHex: trimmed) == nil {
                sendJSONError(connection: connection, message: "HEX 格式无效（需偶数位十六进制字符）")
                return
            }
            let checksum = BLEChecksumMode(rawValue: req.checksumMode ?? "none") ?? .none

            DispatchQueue.main.async {
                self.bluetoothManager?.addSavedPacket(
                    name: req.name ?? "",
                    payload: trimmed,
                    isHex: req.isHex,
                    checksumMode: checksum
                )
                let label = (req.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? req.name!
                    : (req.isHex ? "HEX 数据包" : "UTF-8 数据包")
                let suffix = checksum == .none ? "" : " [\(checksum.shortBadge)]"
                let msg = LANBridgeMessage(
                    id: UUID(),
                    fromPC: true,
                    kind: "packet",
                    title: "已存入蓝牙数据包：\(label)\(suffix)",
                    content: trimmed,
                    timestamp: Self.nowTimeString()
                )
                self.messages.insert(msg, at: 0)
                if self.messages.count > 60 { self.messages.removeLast() }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                let ok = Data("{\"ok\":true}".utf8)
                self.sendHTTPResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: ok)
            }
            return
        }

        sendHTTPResponse(connection: connection, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Not Found".utf8))
    }

    private func sendJSONError(connection: NWConnection, message: String) {
        let escaped = message.replacingOccurrences(of: "\"", with: "\\\"")
        let data = Data("{\"ok\":false,\"error\":\"\(escaped)\"}".utf8)
        sendHTTPResponse(connection: connection, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: data)
    }

    private func sendHTTPResponse(connection: NWConnection, status: String, contentType: String, body: Data) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Access-Control-Allow-Headers: Content-Type\r\n"
        header += "Connection: close\r\n\r\n"

        var packet = Data(header.utf8)
        packet.append(body)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func nowTimeString() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: Date())
    }

    /// 获取当前 iPhone Wi-Fi (en0) 的局域网 IPv4 地址
    static func wifiIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallbackIP: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let interface = current.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp && !isLoopback,
               let addr = interface.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostBuffer,
                    socklen_t(hostBuffer.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: hostBuffer)
                    let name = String(cString: interface.ifa_name)
                    if name == "en0" {
                        return ip
                    }
                    if fallbackIP == nil && !ip.hasPrefix("169.254.") {
                        fallbackIP = ip
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return fallbackIP
    }

    private struct BridgeStateDTO: Encodable {
        let messages: [LANBridgeMessage]
        let savedPacketsCount: Int
    }

    private struct IncomingTextDTO: Decodable {
        let text: String
    }

    private struct IncomingPacketDTO: Decodable {
        let name: String?
        let payload: String
        let isHex: Bool
        let checksumMode: String?
    }

    // MARK: - 内嵌 Windows 端零依赖极简暗黑网页
    private static let webPageHTML = """
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
      <meta charset="UTF-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0" />
      <title>XiaoO 局域网极速互传</title>
      <style>
        * { box-sizing: border-box; }
        body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; background: #0a0c10; color: #f3f6fb; padding: 20px; }
        .wrap { max-width: 780px; margin: 0 auto; display: grid; gap: 16px; }
        .card { background: #161a22; border: 1px solid #262c38; border-radius: 16px; padding: 18px; }
        h1 { margin: 0 0 6px; font-size: 20px; }
        h2 { margin: 0 0 12px; font-size: 15px; color: #9ab3ff; }
        .sub { color: #8c95a6; font-size: 13px; margin: 0; }
        textarea, input, select { width: 100%; background: #0d1016; color: #fff; border: 1px solid #2c3444; border-radius: 10px; padding: 10px 12px; font-size: 14px; font-family: ui-monospace, Consolas, monospace; }
        .row { display: grid; grid-template-columns: 1fr 120px 190px; gap: 10px; margin-bottom: 10px; }
        @media (max-width: 640px) { .row { grid-template-columns: 1fr; } }
        button { background: #3b7bff; color: #fff; border: none; border-radius: 10px; padding: 10px 16px; font-size: 14px; font-weight: 600; cursor: pointer; }
        button:hover { background: #2d6af0; }
        button.sec { background: #262e3d; padding: 6px 12px; font-size: 12px; }
        .bar { display: flex; justify-content: space-between; align-items: center; margin-top: 10px; gap: 10px; }
        .tip { font-size: 13px; color: #6ee7b7; min-height: 18px; }
        .tip.err { color: #f87171; }
        .msg { background: #0d1016; border: 1px solid #232936; border-radius: 12px; padding: 12px; margin-top: 10px; }
        .msg-head { display: flex; justify-content: space-between; align-items: center; font-size: 12px; color: #8c95a6; margin-bottom: 6px; }
        .tag { display: inline-block; padding: 2px 7px; border-radius: 99px; font-size: 11px; font-weight: 600; margin-right: 6px; }
        .tag.pc { background: rgba(59,123,255,0.2); color: #7aa7ff; }
        .tag.phone { background: rgba(52,211,153,0.2); color: #6ee7b7; }
        pre { margin: 0; white-space: pre-wrap; word-break: break-all; font-size: 13px; font-family: ui-monospace, Consolas, monospace; }
      </style>
    </head>
    <body>
      <div class="wrap">
        <div class="card">
          <h1>XiaoO 局域网极速互传</h1>
          <p class="sub">Windows 电脑 ↔ iPhone 同一 Wi-Fi 免云端直传文字、链接与蓝牙 HEX 数据包（当前已存蓝牙包：<span id="pktCount">-</span> 个）</p>
        </div>

        <div class="card">
          <h2>1. 发送文字 / 链接到 iPhone</h2>
          <textarea id="textInput" rows="3" placeholder="粘贴文字、网址或代码片段..."></textarea>
          <div class="bar">
            <span id="textTip" class="tip"></span>
            <button onclick="sendText()">发送到 iPhone</button>
          </div>
        </div>

        <div class="card">
          <h2>2. 直接写入 XiaoO 蓝牙常用数据包</h2>
          <div class="row">
            <input id="pktName" placeholder="名称（可选，如：查询电量）" />
            <select id="pktType">
              <option value="hex">HEX</option>
              <option value="utf8">UTF-8</option>
            </select>
            <select id="pktCrc">
              <option value="none">无自动校验</option>
              <option value="crc16ModbusLE">CRC16-Modbus(低前)</option>
              <option value="crc16ModbusBE">CRC16-Modbus(高前)</option>
              <option value="crc16CCITT">CRC16-CCITT</option>
              <option value="sum8">累加和 Sum8</option>
              <option value="xor8">异或 XOR8</option>
            </select>
          </div>
          <input id="pktPayload" placeholder="输入 HEX（如 AA 55 01 02）或 UTF-8 文本" />
          <div class="bar">
            <span id="pktTip" class="tip"></span>
            <button onclick="sendPacket()">写入蓝牙数据包</button>
          </div>
        </div>

        <div class="card">
          <h2>3. 实时互传记录（自动刷新）</h2>
          <div id="msgList"><p class="sub">暂无记录</p></div>
        </div>
      </div>

      <script>
        async function sendText() {
          const el = document.getElementById('textInput');
          const tip = document.getElementById('textTip');
          const text = el.value.trim();
          if (!text) return;
          const r = await fetch('/api/text', { method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify({text}) });
          const j = await r.json();
          if (j.ok) { el.value = ''; tip.className = 'tip'; tip.textContent = '已发送到 iPhone'; loadMessages(); }
          else { tip.className = 'tip err'; tip.textContent = j.error || '发送失败'; }
        }
        async function sendPacket() {
          const tip = document.getElementById('pktTip');
          const body = {
            name: document.getElementById('pktName').value,
            payload: document.getElementById('pktPayload').value,
            isHex: document.getElementById('pktType').value === 'hex',
            checksumMode: document.getElementById('pktCrc').value
          };
          const r = await fetch('/api/packet', { method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify(body) });
          const j = await r.json();
          if (j.ok) { document.getElementById('pktPayload').value = ''; tip.className = 'tip'; tip.textContent = '已写入 iPhone 蓝牙常用数据包'; loadMessages(); }
          else { tip.className = 'tip err'; tip.textContent = j.error || '写入失败'; }
        }
        function copyText(txt, btn) {
          navigator.clipboard.writeText(txt).then(() => { const old = btn.textContent; btn.textContent = '已复制'; setTimeout(() => btn.textContent = old, 1200); });
        }
        async function loadMessages() {
          try {
            const r = await fetch('/api/messages');
            const data = await r.json();
            document.getElementById('pktCount').textContent = data.savedPacketsCount ?? 0;
            const list = document.getElementById('msgList');
            if (!data.messages || data.messages.length === 0) {
              list.innerHTML = '<p class="sub">暂无记录，在上方输入内容或从 iPhone 发送即可实时同步。</p>';
              return;
            }
            list.innerHTML = '';
            for (const m of data.messages) {
              const div = document.createElement('div');
              div.className = 'msg';
              const head = document.createElement('div');
              head.className = 'msg-head';
              const left = document.createElement('div');
              const tag = document.createElement('span');
              tag.className = 'tag ' + (m.fromPC ? 'pc' : 'phone');
              tag.textContent = m.fromPC ? 'PC → 手机' : '手机 → PC';
              left.appendChild(tag);
              left.appendChild(document.createTextNode(m.title + ' · ' + m.timestamp));
              const btn = document.createElement('button');
              btn.className = 'sec';
              btn.textContent = '复制';
              btn.onclick = () => copyText(m.content, btn);
              head.appendChild(left);
              head.appendChild(btn);
              const pre = document.createElement('pre');
              pre.textContent = m.content;
              div.appendChild(head);
              div.appendChild(pre);
              list.appendChild(div);
            }
          } catch (e) {}
        }
        loadMessages();
        setInterval(loadMessages, 1500);
      </script>
    </body>
    </html>
    """
}
