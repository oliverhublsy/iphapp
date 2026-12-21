import Foundation
import UIKit

enum OfficeCodecError: LocalizedError {
    case missingPart(String)
    case xmlParseFailed(String)
    case invalidStructure(String)
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .missingPart(let part):
            return "文档缺少必要组件：\(part)"
        case .xmlParseFailed(let msg):
            return "XML 解析失败：\(msg)"
        case .invalidStructure(let msg):
            return "文档结构异常：\(msg)"
        case .encodingFailed:
            return "文档编码保存失败"
        }
    }
}

// MARK: - Lossless XML DOM (preserves prefixed tag names, attributes & exact child ordering)
final class SimpleXMLNode {
    enum Child {
        case element(SimpleXMLNode)
        case text(String)
    }

    var name: String
    var attributes: [String: String]
    var attributeOrder: [String]
    var children: [Child] = []

    init(name: String, attributes: [String: String] = [:], attributeOrder: [String]? = nil) {
        self.name = name
        self.attributes = attributes
        if let order = attributeOrder {
            self.attributeOrder = order
        } else {
            self.attributeOrder = attributes.keys.sorted()
        }
    }

    var localName: String {
        if let idx = name.lastIndex(of: ":") {
            return String(name[name.index(after: idx)...])
        }
        return name
    }

    func attribute(_ key: String) -> String? {
        attributes[key]
    }

    func setAttribute(_ key: String, value: String?) {
        if let value {
            if attributes[key] == nil && !attributeOrder.contains(key) {
                attributeOrder.append(key)
            }
            attributes[key] = value
        } else {
            attributes.removeValue(forKey: key)
            attributeOrder.removeAll { $0 == key }
        }
    }

    func appendElement(_ child: SimpleXMLNode) {
        children.append(.element(child))
    }

    func appendText(_ text: String) {
        guard !text.isEmpty else { return }
        if case .text(let last) = children.last {
            children[children.count - 1] = .text(last + text)
        } else {
            children.append(.text(text))
        }
    }

    var elementChildren: [SimpleXMLNode] {
        children.compactMap {
            if case .element(let node) = $0 { return node }
            return nil
        }
    }

    func firstChild(named target: String) -> SimpleXMLNode? {
        for child in children {
            if case .element(let node) = child, node.name == target || node.localName == target {
                return node
            }
        }
        return nil
    }

    func children(named target: String) -> [SimpleXMLNode] {
        var out: [SimpleXMLNode] = []
        for child in children {
            if case .element(let node) = child, node.name == target || node.localName == target {
                out.append(node)
            }
        }
        return out
    }

    var textContent: String {
        var out = ""
        for child in children {
            switch child {
            case .text(let s): out += s
            case .element(let n): out += n.textContent
            }
        }
        return out
    }

    func serialize(includeDeclaration: Bool = true) -> String {
        var out = includeDeclaration ? "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" : ""
        write(into: &out)
        return out
    }

    private func write(into out: inout String) {
        out += "<\(name)"
        var emittedKeys = Set<String>()
        for key in attributeOrder {
            if let val = attributes[key] {
                emittedKeys.insert(key)
                out += " \(key)=\"\(Self.escapeAttr(val))\""
            }
        }
        for key in attributes.keys.sorted() where !emittedKeys.contains(key) {
            if let val = attributes[key] {
                out += " \(key)=\"\(Self.escapeAttr(val))\""
            }
        }
        if children.isEmpty {
            out += "/>"
            return
        }
        out += ">"
        for child in children {
            switch child {
            case .text(let text):
                out += Self.escapeText(text)
            case .element(let node):
                node.write(into: &out)
            }
        }
        out += "</\(name)>"
    }

    static func escapeText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func escapeAttr(_ text: String) -> String {
        escapeText(text)
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

final class SimpleXMLParser: NSObject, XMLParserDelegate {
    private var stack: [SimpleXMLNode] = []
    private var rootNode: SimpleXMLNode?
    private var parseError: Error?

    static func parse(_ data: Data) throws -> SimpleXMLNode {
        let handler = SimpleXMLParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.delegate = handler
        let ok = parser.parse()
        if !ok || handler.rootNode == nil {
            let reason = handler.parseError?.localizedDescription
                ?? parser.parserError?.localizedDescription
                ?? "无效的 XML 内容"
            throw OfficeCodecError.xmlParseFailed(reason)
        }
        return handler.rootNode!
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let node = SimpleXMLNode(name: elementName, attributes: attributeDict)
        if let parent = stack.last {
            parent.appendElement(node)
        } else {
            rootNode = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.appendText(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) {
            stack.last?.appendText(text)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if !stack.isEmpty {
            stack.removeLast()
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }
}

// MARK: - DOCX Lossless Editor Codec
struct DocxParagraphData: Identifiable, Hashable {
    let id: UUID
    let bodyChildIndex: Int?
    var styleLabel: String
    var text: String
    var hasEmbeddedMedia: Bool
    var isModified: Bool
}

struct DocxTableData: Identifiable, Hashable {
    let id: UUID
    let bodyChildIndex: Int
    var rows: [[String]]
    var isModified: Bool
}

enum DocxEditableBlock: Identifiable, Hashable {
    case paragraph(DocxParagraphData)
    case table(DocxTableData)

    var id: UUID {
        switch self {
        case .paragraph(let p): return p.id
        case .table(let t): return t.id
        }
    }
}

struct DocxDocumentModel {
    var archive: MiniZipArchive
    var blocks: [DocxEditableBlock]
    var deletedBodyIndices: Set<Int> = []
}

enum DocxCodec {
    private static let documentXMLPath = "word/document.xml"

    static func load(from data: Data) throws -> DocxDocumentModel {
        let archive = try MiniZipArchive(data: data)
        guard let docXML = archive.data(for: documentXMLPath) else {
            throw OfficeCodecError.missingPart(documentXMLPath)
        }
        let root = try SimpleXMLParser.parse(docXML)
        guard let body = root.firstChild(named: "body") else {
            throw OfficeCodecError.invalidStructure("缺少 word/document.xml body 节点")
        }

        var blocks: [DocxEditableBlock] = []
        var bodyChildIndex = 0
        for child in body.children {
            guard case .element(let elem) = child else { continue }
            defer { bodyChildIndex += 1 }

            switch elem.localName {
            case "p":
                let (text, hasMedia) = extractParagraphTextAndMedia(elem)
                let styleLabel = extractParagraphStyleLabel(elem)
                blocks.append(
                    .paragraph(
                        DocxParagraphData(
                            id: UUID(),
                            bodyChildIndex: bodyChildIndex,
                            styleLabel: styleLabel,
                            text: text,
                            hasEmbeddedMedia: hasMedia,
                            isModified: false
                        )
                    )
                )
            case "tbl":
                let rows = extractTableRows(elem)
                if !rows.isEmpty {
                    blocks.append(
                        .table(
                            DocxTableData(
                                id: UUID(),
                                bodyChildIndex: bodyChildIndex,
                                rows: rows,
                                isModified: false
                            )
                        )
                    )
                }
            default:
                break
            }
        }

        return DocxDocumentModel(archive: archive, blocks: blocks)
    }

    static func save(model: DocxDocumentModel) throws -> Data {
        var archive = model.archive
        guard let docXML = archive.data(for: documentXMLPath) else {
            throw OfficeCodecError.missingPart(documentXMLPath)
        }
        let root = try SimpleXMLParser.parse(docXML)
        guard let body = root.firstChild(named: "body") else {
            throw OfficeCodecError.invalidStructure("缺少 word/document.xml body 节点")
        }

        // 记录原始 body 子元素索引 -> 元素节点映射
        var elemPositions: [(childIndex: Int, node: SimpleXMLNode)] = []
        for (idx, child) in body.children.enumerated() {
            if case .element(let node) = child {
                elemPositions.append((idx, node))
            }
        }

        // 1. 原地更新被修改的段落与表格
        for block in model.blocks {
            switch block {
            case .paragraph(let p):
                if p.isModified, let bIdx = p.bodyChildIndex, bIdx < elemPositions.count {
                    updateParagraphNode(elemPositions[bIdx].node, withText: p.text)
                }
            case .table(let t):
                if t.isModified, t.bodyChildIndex < elemPositions.count {
                    updateTableNode(elemPositions[t.bodyChildIndex].node, withRows: t.rows)
                }
            }
        }

        // 2. 删除用户移除的段落（从后往前避免索引偏移）
        let deletedChildPositions: Set<Int> = Set(
            model.deletedBodyIndices.compactMap { bIdx in
                bIdx >= 0 && bIdx < elemPositions.count ? elemPositions[bIdx].childIndex : nil
            }
        )
        if !deletedChildPositions.isEmpty {
            body.children = body.children.enumerated().compactMap { idx, child in
                deletedChildPositions.contains(idx) ? nil : child
            }
        }

        // 3. 在 <w:sectPr> 之前追加新增段落
        let newParagraphs: [DocxParagraphData] = model.blocks.compactMap { block in
            if case .paragraph(let p) = block, p.bodyChildIndex == nil {
                return p
            }
            return nil
        }
        if !newParagraphs.isEmpty {
            let insertIndex = body.children.firstIndex { child in
                if case .element(let node) = child, node.localName == "sectPr" {
                    return true
                }
                return false
            } ?? body.children.count

            var newChildren: [SimpleXMLNode.Child] = []
            for p in newParagraphs {
                let pNode = SimpleXMLNode(name: "w:p")
                updateParagraphNode(pNode, withText: p.text)
                newChildren.append(.element(pNode))
            }
            body.children.insert(contentsOf: newChildren, at: insertIndex)
        }

        let xmlString = root.serialize(includeDeclaration: true)
        guard let xmlData = xmlString.data(using: .utf8) else {
            throw OfficeCodecError.encodingFailed
        }
        archive.setData(xmlData, for: documentXMLPath)
        return try archive.encode()
    }

    static func createSimpleDocx(fromText text: String) throws -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        </Types>
        """

        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """

        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var pNodes = ""
        for line in lines {
            if line.isEmpty {
                pNodes += "<w:p/>"
            } else {
                pNodes += "<w:p><w:r><w:t xml:space=\"preserve\">\(SimpleXMLNode.escapeText(line))</w:t></w:r></w:p>"
            }
        }
        let docXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <w:body>
            \(pNodes)
            <w:sectPr/>
          </w:body>
        </w:document>
        """

        var archive = MiniZipArchive()
        guard let ctData = contentTypes.data(using: .utf8),
              let relsData = rels.data(using: .utf8),
              let docData = docXML.data(using: .utf8) else {
            throw OfficeCodecError.encodingFailed
        }
        archive.setData(ctData, for: "[Content_Types].xml")
        archive.setData(relsData, for: "_rels/.rels")
        archive.setData(docData, for: documentXMLPath)
        return try archive.encode()
    }

    private static func extractParagraphStyleLabel(_ pNode: SimpleXMLNode) -> String {
        guard let pPr = pNode.firstChild(named: "pPr"),
              let pStyle = pPr.firstChild(named: "pStyle"),
              let val = pStyle.attribute("w:val") ?? pStyle.attribute("val") else {
            return "正文"
        }
        let low = val.lowercased()
        if low.contains("heading1") || low == "1" || low == "title" { return "标题 1" }
        if low.contains("heading2") || low == "2" || low == "subtitle" { return "标题 2" }
        if low.contains("heading3") || low == "3" { return "标题 3" }
        if low.contains("heading4") || low == "4" { return "标题 4" }
        if low.contains("list") || low.contains("bullet") { return "列表" }
        return val
    }

    private static func extractParagraphTextAndMedia(_ pNode: SimpleXMLNode) -> (String, Bool) {
        var text = ""
        var hasMedia = false
        for child in pNode.elementChildren {
            if child.localName == "r" {
                let (rText, rMedia) = extractRunTextAndMedia(child)
                text += rText
                if rMedia { hasMedia = true }
            } else if child.localName == "hyperlink" {
                for r in child.children(named: "r") {
                    let (rText, rMedia) = extractRunTextAndMedia(r)
                    text += rText
                    if rMedia { hasMedia = true }
                }
            }
        }
        return (text, hasMedia)
    }

    private static func extractRunTextAndMedia(_ rNode: SimpleXMLNode) -> (String, Bool) {
        var text = ""
        var hasMedia = false
        for child in rNode.elementChildren {
            switch child.localName {
            case "t":
                text += child.textContent
            case "tab":
                text += "\t"
            case "br", "cr":
                text += "\n"
            case "drawing", "pict", "object":
                hasMedia = true
            default:
                if containsMediaDescendant(child) {
                    hasMedia = true
                }
            }
        }
        return (text, hasMedia)
    }

    private static func containsMediaDescendant(_ node: SimpleXMLNode) -> Bool {
        if node.localName == "drawing" || node.localName == "pict" || node.localName == "blip" || node.localName == "imagedata" {
            return true
        }
        return node.elementChildren.contains { containsMediaDescendant($0) }
    }

    private static func updateParagraphNode(_ pNode: SimpleXMLNode, withText newText: String) {
        var preservedChildren: [SimpleXMLNode.Child] = []
        var firstRPr: SimpleXMLNode?

        for child in pNode.children {
            guard case .element(let elem) = child else { continue }
            if elem.localName == "pPr" {
                preservedChildren.append(.element(elem))
            } else if elem.localName == "r" {
                if firstRPr == nil, let rPr = elem.firstChild(named: "rPr") {
                    firstRPr = rPr
                }
                if containsMediaDescendant(elem) {
                    // 保留内嵌图片/图形 run，不破坏文档媒体内容
                    preservedChildren.append(.element(elem))
                }
            } else if elem.localName == "bookmarkStart" || elem.localName == "bookmarkEnd" {
                preservedChildren.append(.element(elem))
            }
        }

        let lines = newText.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        if !newText.isEmpty {
            let run = SimpleXMLNode(name: "w:r")
            if let rPr = firstRPr {
                run.appendElement(rPr)
            }
            for (idx, line) in lines.enumerated() {
                if idx > 0 {
                    run.appendElement(SimpleXMLNode(name: "w:br"))
                }
                if !line.isEmpty {
                    let tNode = SimpleXMLNode(name: "w:t")
                    tNode.setAttribute("xml:space", value: "preserve")
                    tNode.appendText(line)
                    run.appendElement(tNode)
                }
            }
            preservedChildren.append(.element(run))
        }

        pNode.children = preservedChildren
    }

    private static func extractTableRows(_ tblNode: SimpleXMLNode) -> [[String]] {
        var rows: [[String]] = []
        for tr in tblNode.children(named: "tr") {
            var cells: [String] = []
            for tc in tr.children(named: "tc") {
                let pTexts = tc.children(named: "p").map { extractParagraphTextAndMedia($0).0 }
                cells.append(pTexts.joined(separator: "\n"))
            }
            rows.append(cells)
        }
        return rows
    }

    private static func updateTableNode(_ tblNode: SimpleXMLNode, withRows rows: [[String]]) {
        let trNodes = tblNode.children(named: "tr")
        for (rIdx, tr) in trNodes.enumerated() {
            guard rIdx < rows.count else { break }
            let tcNodes = tr.children(named: "tc")
            for (cIdx, tc) in tcNodes.enumerated() {
                guard cIdx < rows[rIdx].count else { break }
                let newVal = rows[rIdx][cIdx]
                let pNodes = tc.children(named: "p")
                if let firstP = pNodes.first {
                    updateParagraphNode(firstP, withText: newVal)
                    // 清空该单元格多余段落的文本，保持 tcPr 结构
                    for extraP in pNodes.dropFirst() {
                        updateParagraphNode(extraP, withText: "")
                    }
                } else {
                    let newP = SimpleXMLNode(name: "w:p")
                    updateParagraphNode(newP, withText: newVal)
                    tc.appendElement(newP)
                }
            }
        }
    }
}

// MARK: - XLSX Multi-Sheet Lossless Editor Codec
struct XlsxCellCoord: Hashable, Comparable {
    let row: Int // 0-based
    let col: Int // 0-based

    static func < (lhs: XlsxCellCoord, rhs: XlsxCellCoord) -> Bool {
        if lhs.row != rhs.row { return lhs.row < rhs.row }
        return lhs.col < rhs.col
    }

    var reference: String {
        "\(Self.columnName(for: col))\(row + 1)"
    }

    static func columnName(for index: Int) -> String {
        var n = index + 1
        var chars: [Character] = []
        while n > 0 {
            let rem = (n - 1) % 26
            if let scalar = UnicodeScalar(65 + rem) {
                chars.append(Character(scalar))
            }
            n = (n - 1) / 26
        }
        return String(chars.reversed())
    }

    static func parseRef(_ ref: String) -> XlsxCellCoord? {
        var letters = ""
        var digits = ""
        for ch in ref.uppercased() {
            if ch.isASCII && ch.isLetter {
                letters.append(ch)
            } else if ch.isASCII && ch.isNumber {
                digits.append(ch)
            }
        }
        guard !letters.isEmpty, let row1 = Int(digits), row1 >= 1 else { return nil }
        var colVal = 0
        for ch in letters.utf8 {
            colVal = colVal * 26 + Int(ch - 64)
        }
        guard colVal >= 1 else { return nil }
        return XlsxCellCoord(row: row1 - 1, col: colVal - 1)
    }
}

struct XlsxCell: Hashable {
    var displayValue: String
    var formula: String?
    var isModified: Bool = false
    var hadFormulaOriginally: Bool = false
}

struct XlsxSheet: Identifiable, Hashable {
    let id: String
    var name: String
    let zipPath: String
    var rowCount: Int
    var colCount: Int
    var cells: [XlsxCellCoord: XlsxCell]

    func cellText(row: Int, col: Int) -> String {
        cells[XlsxCellCoord(row: row, col: col)]?.displayValue ?? ""
    }

    func editableText(row: Int, col: Int) -> String {
        guard let cell = cells[XlsxCellCoord(row: row, col: col)] else { return "" }
        if let f = cell.formula, !f.isEmpty {
            return f.hasPrefix("=") ? f : "=\(f)"
        }
        return cell.displayValue
    }

    mutating func setCell(row: Int, col: Int, rawInput: String) {
        let coord = XlsxCellCoord(row: row, col: col)
        let prev = cells[coord]
        let hadFormula = prev?.hadFormulaOriginally ?? (prev?.formula != nil)
        if rawInput.hasPrefix("=") {
            let fBody = String(rawInput.dropFirst())
            cells[coord] = XlsxCell(
                displayValue: rawInput,
                formula: fBody,
                isModified: true,
                hadFormulaOriginally: hadFormula
            )
        } else {
            cells[coord] = XlsxCell(
                displayValue: rawInput,
                formula: nil,
                isModified: true,
                hadFormulaOriginally: hadFormula
            )
        }
        if row + 1 > rowCount { rowCount = row + 1 }
        if col + 1 > colCount { colCount = col + 1 }
    }
}

struct XlsxWorkbookModel {
    var archive: MiniZipArchive
    var sheets: [XlsxSheet]
}

enum XlsxCodec {
    static func load(from data: Data) throws -> XlsxWorkbookModel {
        let archive = try MiniZipArchive(data: data)
        let sharedStrings = parseSharedStrings(from: archive)
        let relsMap = parseWorkbookRels(from: archive)

        guard let wbData = archive.data(for: "xl/workbook.xml") else {
            throw OfficeCodecError.missingPart("xl/workbook.xml")
        }
        let wbRoot = try SimpleXMLParser.parse(wbData)
        guard let sheetsElem = wbRoot.firstChild(named: "sheets") else {
            throw OfficeCodecError.invalidStructure("缺少 workbook sheets 节点")
        }

        var sheets: [XlsxSheet] = []
        for (idx, sheetElem) in sheetsElem.children(named: "sheet").enumerated() {
            let name = sheetElem.attribute("name") ?? "Sheet\(idx + 1)"
            let rId = sheetElem.attribute("r:id") ?? sheetElem.attribute("id") ?? ""
            let targetRaw = relsMap[rId] ?? "worksheets/sheet\(idx + 1).xml"
            let zipPath = resolveWorkbookTarget(targetRaw)

            guard let sheetXML = archive.data(for: zipPath) else {
                continue
            }
            let (cells, maxRow, maxCol) = parseSheetCells(xmlData: sheetXML, sharedStrings: sharedStrings)
            sheets.append(
                XlsxSheet(
                    id: "\(idx)_\(zipPath)",
                    name: name,
                    zipPath: zipPath,
                    rowCount: max(maxRow, 12),
                    colCount: max(maxCol, 6),
                    cells: cells
                )
            )
        }

        guard !sheets.isEmpty else {
            throw OfficeCodecError.invalidStructure("未找到可编辑的工作表")
        }
        return XlsxWorkbookModel(archive: archive, sheets: sheets)
    }

    static func save(workbook: XlsxWorkbookModel) throws -> Data {
        var archive = workbook.archive
        var needsDropCalcChain = false

        for sheet in workbook.sheets {
            let modified = sheet.cells.filter { $0.value.isModified }
            guard !modified.isEmpty else { continue }

            guard let sheetXML = archive.data(for: sheet.zipPath) else {
                throw OfficeCodecError.missingPart(sheet.zipPath)
            }
            let root = try SimpleXMLParser.parse(sheetXML)
            guard let sheetData = root.firstChild(named: "sheetData") else {
                throw OfficeCodecError.invalidStructure("缺少 sheetData 节点：\(sheet.name)")
            }

            // 建立 rowNumber(1-based) -> row node 索引
            var rowsByNumber: [Int: SimpleXMLNode] = [:]
            for rNode in sheetData.children(named: "row") {
                if let rAttr = rNode.attribute("r"), let rNum = Int(rAttr) {
                    rowsByNumber[rNum] = rNode
                }
            }

            let sortedCoords = modified.keys.sorted()
            for coord in sortedCoords {
                guard let cell = modified[coord] else { continue }
                if cell.hadFormulaOriginally || cell.formula != nil {
                    needsDropCalcChain = true
                }
                let rowNum = coord.row + 1
                let rowNode: SimpleXMLNode
                if let existing = rowsByNumber[rowNum] {
                    rowNode = existing
                } else {
                    let created = SimpleXMLNode(name: "row", attributes: ["r": "\(rowNum)"], attributeOrder: ["r"])
                    insertSortedRow(created, rowNum: rowNum, into: sheetData)
                    rowsByNumber[rowNum] = created
                    rowNode = created
                }

                let ref = coord.reference
                let cellNode: SimpleXMLNode
                if let existingCell = rowNode.children(named: "c").first(where: { $0.attribute("r") == ref }) {
                    cellNode = existingCell
                } else {
                    let created = SimpleXMLNode(name: "c", attributes: ["r": ref], attributeOrder: ["r"])
                    insertSortedCell(created, col: coord.col, into: rowNode)
                    cellNode = created
                }

                writeCellNode(cellNode, cell: cell)
            }

            let serialized = root.serialize(includeDeclaration: true)
            guard let outData = serialized.data(using: .utf8) else {
                throw OfficeCodecError.encodingFailed
            }
            archive.setData(outData, for: sheet.zipPath)
        }

        // 若改动涉及公式单元格，移除 calcChain.xml 及对应引用，避免 Excel 提示“需要修复”
        if needsDropCalcChain {
            archive.removeEntry(named: "xl/calcChain.xml")
            removeCalcChainReferences(in: &archive)
        }

        return try archive.encode()
    }

    private static func writeCellNode(_ cNode: SimpleXMLNode, cell: XlsxCell) {
        let styleAttr = cNode.attribute("s")
        let refAttr = cNode.attribute("r")
        cNode.children = []
        if let refAttr {
            cNode.setAttribute("r", value: refAttr)
        }
        cNode.setAttribute("s", value: styleAttr)

        if let formula = cell.formula, !formula.isEmpty {
            cNode.setAttribute("t", value: nil)
            let fNode = SimpleXMLNode(name: "f")
            fNode.appendText(formula)
            cNode.appendElement(fNode)
            return
        }

        let val = cell.displayValue
        if val.isEmpty {
            cNode.setAttribute("t", value: nil)
            return
        }

        if isExcelNumericLiteral(val) {
            cNode.setAttribute("t", value: nil)
            let vNode = SimpleXMLNode(name: "v")
            vNode.appendText(val)
            cNode.appendElement(vNode)
        } else {
            // 使用 inlineStr 写入字符串，完全不修改 sharedStrings.xml，确保其余单元格零破坏
            cNode.setAttribute("t", value: "inlineStr")
            let isNode = SimpleXMLNode(name: "is")
            let tNode = SimpleXMLNode(name: "t")
            tNode.setAttribute("xml:space", value: "preserve")
            tNode.appendText(val)
            isNode.appendElement(tNode)
            cNode.appendElement(isNode)
        }
    }

    /// 判断是否为纯数字（排除前导零编码如 "00123"，避免丢失工号/邮编前导零）
    private static func isExcelNumericLiteral(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed == text, !trimmed.isEmpty else { return false }
        var body = trimmed
        if body.hasPrefix("-") || body.hasPrefix("+") {
            body.removeFirst()
        }
        guard !body.isEmpty else { return false }
        if body.count > 1 && body.hasPrefix("0") && !body.hasPrefix("0.") {
            return false
        }
        guard let num = Double(trimmed), num.isFinite else { return false }
        return true
    }

    private static func insertSortedRow(_ newRow: SimpleXMLNode, rowNum: Int, into sheetData: SimpleXMLNode) {
        for (idx, child) in sheetData.children.enumerated() {
            if case .element(let elem) = child, elem.localName == "row",
               let rStr = elem.attribute("r"), let rVal = Int(rStr), rVal > rowNum {
                sheetData.children.insert(.element(newRow), at: idx)
                return
            }
        }
        sheetData.appendElement(newRow)
    }

    private static func insertSortedCell(_ newCell: SimpleXMLNode, col: Int, into rowNode: SimpleXMLNode) {
        for (idx, child) in rowNode.children.enumerated() {
            if case .element(let elem) = child, elem.localName == "c",
               let ref = elem.attribute("r"), let coord = XlsxCellCoord.parseRef(ref), coord.col > col {
                rowNode.children.insert(.element(newCell), at: idx)
                return
            }
        }
        rowNode.appendElement(newCell)
    }

    private static func parseSharedStrings(from archive: MiniZipArchive) -> [String] {
        guard let data = archive.data(for: "xl/sharedStrings.xml"),
              let root = try? SimpleXMLParser.parse(data) else {
            return []
        }
        var out: [String] = []
        for si in root.children(named: "si") {
            var text = ""
            for child in si.elementChildren {
                if child.localName == "t" {
                    text += child.textContent
                } else if child.localName == "r" {
                    for t in child.children(named: "t") {
                        text += t.textContent
                    }
                }
            }
            out.append(text)
        }
        return out
    }

    private static func parseWorkbookRels(from archive: MiniZipArchive) -> [String: String] {
        guard let data = archive.data(for: "xl/_rels/workbook.xml.rels"),
              let root = try? SimpleXMLParser.parse(data) else {
            return [:]
        }
        var map: [String: String] = [:]
        for rel in root.children(named: "Relationship") {
            if let id = rel.attribute("Id"), let target = rel.attribute("Target") {
                map[id] = target
            }
        }
        return map
    }

    private static func resolveWorkbookTarget(_ target: String) -> String {
        var t = target.replacingOccurrences(of: "\\", with: "/")
        while t.hasPrefix("/") {
            t.removeFirst()
        }
        if t.hasPrefix("xl/") {
            return t
        }
        return "xl/\(t)"
    }

    private static func parseSheetCells(
        xmlData: Data,
        sharedStrings: [String]
    ) -> ([XlsxCellCoord: XlsxCell], Int, Int) {
        guard let root = try? SimpleXMLParser.parse(xmlData),
              let sheetData = root.firstChild(named: "sheetData") else {
            return ([:], 12, 6)
        }
        var cells: [XlsxCellCoord: XlsxCell] = [:]
        var maxRow = 0
        var maxCol = 0

        for rowNode in sheetData.children(named: "row") {
            let rowIdxHint = (Int(rowNode.attribute("r") ?? "") ?? 1) - 1
            for (cFallback, cNode) in rowNode.children(named: "c").enumerated() {
                let coord = cNode.attribute("r").flatMap(XlsxCellCoord.parseRef)
                    ?? XlsxCellCoord(row: max(0, rowIdxHint), col: cFallback)

                let cellType = cNode.attribute("t") ?? ""
                let formula = cNode.firstChild(named: "f")?.textContent
                var display = ""

                if cellType == "s", let vText = cNode.firstChild(named: "v")?.textContent,
                   let idx = Int(vText.trimmingCharacters(in: .whitespaces)),
                   idx >= 0, idx < sharedStrings.count {
                    display = sharedStrings[idx]
                } else if cellType == "inlineStr", let isNode = cNode.firstChild(named: "is") {
                    if let directT = isNode.firstChild(named: "t") {
                        display = directT.textContent
                    } else {
                        display = isNode.textContent
                    }
                } else if cellType == "b", let vText = cNode.firstChild(named: "v")?.textContent {
                    display = (vText.trimmingCharacters(in: .whitespaces) == "1") ? "TRUE" : "FALSE"
                } else if let vText = cNode.firstChild(named: "v")?.textContent {
                    display = vText
                } else if let f = formula {
                    display = "=\(f)"
                }

                if !display.isEmpty || formula != nil {
                    cells[coord] = XlsxCell(
                        displayValue: display,
                        formula: formula,
                        isModified: false,
                        hadFormulaOriginally: formula != nil
                    )
                    maxRow = max(maxRow, coord.row + 1)
                    maxCol = max(maxCol, coord.col + 1)
                }
            }
        }
        return (cells, maxRow, maxCol)
    }

    private static func removeCalcChainReferences(in archive: inout MiniZipArchive) {
        if let ctData = archive.data(for: "[Content_Types].xml"),
           let ctRoot = try? SimpleXMLParser.parse(ctData) {
            ctRoot.children.removeAll { child in
                if case .element(let elem) = child, elem.localName == "Override",
                   let partName = elem.attribute("PartName")?.lowercased(),
                   partName.contains("calcchain") {
                    return true
                }
                return false
            }
            if let out = ctRoot.serialize(includeDeclaration: true).data(using: .utf8) {
                archive.setData(out, for: "[Content_Types].xml")
            }
        }

        if let relsData = archive.data(for: "xl/_rels/workbook.xml.rels"),
           let relsRoot = try? SimpleXMLParser.parse(relsData) {
            relsRoot.children.removeAll { child in
                if case .element(let elem) = child, elem.localName == "Relationship",
                   let target = elem.attribute("Target")?.lowercased(),
                   target.contains("calcchain") {
                    return true
                }
                return false
            }
            if let out = relsRoot.serialize(includeDeclaration: true).data(using: .utf8) {
                archive.setData(out, for: "xl/_rels/workbook.xml.rels")
            }
        }
    }
}

// MARK: - Legacy .doc Format Detection, Extraction & Word-compatible RTF Saver
enum LegacyDocFormat {
    case docxZip
    case rtf
    case html
    case binaryOLE2
}

enum LegacyDocCodec {
    static func detectFormat(_ data: Data) -> LegacyDocFormat {
        let prefix = Array(data.prefix(16))
        if prefix.count >= 4 && prefix[0] == 0x50 && prefix[1] == 0x4b && prefix[2] == 0x03 && prefix[3] == 0x04 {
            return .docxZip
        }
        if prefix.count >= 5 {
            let asciiHead = String(decoding: prefix.prefix(12), as: UTF8.self).lowercased()
            if asciiHead.hasPrefix("{\\rtf") {
                return .rtf
            }
            if asciiHead.contains("<html") || asciiHead.contains("<!doc") || asciiHead.contains("<meta") {
                return .html
            }
        }
        if prefix.count >= 8
            && prefix[0] == 0xd0 && prefix[1] == 0xcf && prefix[2] == 0x11 && prefix[3] == 0xe0 {
            return .binaryOLE2
        }
        return .html
    }

    static func extractText(from data: Data, format: LegacyDocFormat) -> String? {
        switch format {
        case .docxZip:
            if let model = try? DocxCodec.load(from: data) {
                let parts: [String] = model.blocks.compactMap { block in
                    switch block {
                    case .paragraph(let p): return p.text
                    case .table(let t): return t.rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
                    }
                }
                return parts.joined(separator: "\n")
            }
            return nil
        case .rtf:
            if let attr = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            ) {
                return attr.string
            }
            return nil
        case .html:
            if let attr = try? NSAttributedString(
                data: data,
                options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue
                ],
                documentAttributes: nil
            ) {
                let s = attr.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { return attr.string }
            }
            if let utf8 = String(data: data, encoding: .utf8) {
                return utf8
            }
            return nil
        case .binaryOLE2:
            return extractBestEffortTextFromOLE2(data)
        }
    }

    static func encodeAsWordCompatibleRTF(text: String) throws -> Data {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12),
            .foregroundColor: UIColor.black
        ]
        let attr = NSAttributedString(string: text, attributes: attrs)
        return try attr.data(
            from: NSRange(location: 0, length: attr.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    private static func extractBestEffortTextFromOLE2(_ data: Data) -> String? {
        // 仅在 WKWebView OfficeKit 未能提取 innerText 时使用的保底文本扫描
        let bytes = [UInt8](data)
        var bestChunks: [String] = []
        var i = 0
        while i + 1 < bytes.count {
            var utf16Units: [UInt16] = []
            var j = i
            while j + 1 < bytes.count {
                let u = UInt16(bytes[j]) | (UInt16(bytes[j + 1]) << 8)
                let isReadable = (u >= 0x4e00 && u <= 0x9fff)
                    || (u >= 0x20 && u <= 0x7e)
                    || (u == 0x0a || u == 0x0d || u == 0x09)
                    || (u >= 0x3000 && u <= 0x303f)
                    || (u >= 0xff00 && u <= 0xffef)
                if isReadable {
                    utf16Units.append(u)
                    j += 2
                } else {
                    break
                }
            }
            if utf16Units.count >= 6 {
                let s = String(utf16CodeUnits: utf16Units, count: utf16Units.count)
                    .replacingOccurrences(of: "\r", with: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if s.count >= 6 && !s.contains("Root Entry") && !s.contains("WordDocument") {
                    bestChunks.append(s)
                }
                i = j + 2
            } else {
                i += 2
            }
        }
        guard !bestChunks.isEmpty else { return nil }
        return bestChunks.joined(separator: "\n\n")
    }
}
