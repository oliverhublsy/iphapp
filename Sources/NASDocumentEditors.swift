import PDFKit
import QuickLook
import SwiftUI
import UIKit
import WebKit

private enum DocEditorMode {
    case loading
    case markdown
    case plainText
    case canvas
    case docx
    case legacyDoc
    case xlsx
    case pdf
    case image
    case binary
}

// MARK: - 文档在线查看与多格式编辑详情页
struct NASDocDetailView: View {
    @ObservedObject var nasClient: NASClient
    let item: NASDocItem
    let onChanged: () -> Void

    @State private var mode: DocEditorMode = .loading
    @State private var preview: NASDocPreview?
    @State private var isEditing = false
    @State private var isSaving = false
    @State private var statusText: String?
    @State private var statusIsError = false

    // 文本 / Markdown / Legacy .doc 编辑缓冲
    @State private var editorText = ""
    @State private var rawCanvasJSON = ""

    // .docx 结构化编辑模型
    @State private var docxModel: DocxDocumentModel?
    @State private var isLoadingDocxEditor = false

    // .doc 本地预览与提取文本
    @State private var localDocFileURL: URL?
    @State private var localDocReloadToken = 0
    @State private var legacyDocExtractedText = ""
    @State private var legacyDocFormat: LegacyDocFormat = .binaryOLE2

    // .xlsx 多工作表模型
    @State private var xlsxWorkbook: XlsxWorkbookModel?

    // .pdf 原生文档与批注状态
    @State private var pdfDocument: PDFDocument?
    @State private var pdfCurrentPageIndex = 0
    @State private var pdfPageCount = 0
    @State private var pdfTool: PDFAnnotationTool = .none
    @State private var pdfInkColor: UIColor = .systemRed
    @State private var pdfUndoStack: [(pageIndex: Int, annotation: PDFAnnotation)] = []
    @State private var showPDFTextAlert = false
    @State private var pdfTextInput = ""
    @State private var showPDFDeletePageConfirm = false

    // QuickLook（修复右上角眼睛图标无限弹出/隐藏 bug：使用稳定 @State 实例而非计算 Binding）
    @State private var quickLookItem: QuickLookWrapper?
    @State private var isOpeningQuickLook = false
    @State private var shareURL: URL?
    @State private var showShare = false

    private var fileExt: String {
        let e = item.ext.lowercased()
        if !e.isEmpty { return e }
        let pathExt = (item.name as NSString).pathExtension.lowercased()
        return pathExt.isEmpty ? "" : ".\(pathExt)"
    }

    private var canEditCurrentDoc: Bool {
        switch mode {
        case .markdown, .plainText, .docx, .legacyDoc, .xlsx, .pdf:
            return true
        case .loading, .canvas, .image, .binary:
            return false
        }
    }

    var body: some View {
        ZStack {
            BLEPalette.background.ignoresSafeArea()

            VStack(spacing: 0) {
                if let statusText {
                    HStack(spacing: 6) {
                        Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption2)
                        Text(statusText)
                            .font(.caption)
                            .lineLimit(2)
                        Spacer()
                        Button {
                            self.statusText = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.6))
                        }
                    }
                    .foregroundStyle(statusIsError ? Color.red : Color.green)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background((statusIsError ? Color.red : Color.green).opacity(0.12))
                }

                contentBody
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if canEditCurrentDoc {
                    if isEditing {
                        Button("取消") {
                            cancelEditing()
                        }
                        .font(.subheadline)
                        .disabled(isSaving)

                        Button {
                            Task { await saveCurrentDoc() }
                        } label: {
                            if isSaving {
                                ProgressView().tint(BLEPalette.accentBlue)
                            } else {
                                Text("保存").fontWeight(.semibold)
                            }
                        }
                        .disabled(isSaving)
                    } else {
                        Button("编辑") {
                            Task { await enterEditMode() }
                        }
                        .disabled(isLoadingDocxEditor)
                    }
                }

                Button {
                    Task { await openQuickLook() }
                } label: {
                    if isOpeningQuickLook {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "eye")
                    }
                }
                .disabled(isOpeningQuickLook)

                Button {
                    Task { await shareFile() }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .task {
            await loadDocument()
        }
        .sheet(isPresented: $showShare) {
            if let shareURL {
                BackupShareSheet(items: [shareURL])
            }
        }
        .sheet(item: $quickLookItem) { wrapper in
            QuickLookPreviewSheet(url: wrapper.url)
        }
        .alert("添加文字批注", isPresented: $showPDFTextAlert) {
            TextField("请输入批注内容", text: $pdfTextInput)
            Button("取消", role: .cancel) { pdfTextInput = "" }
            Button("添加到当前页") {
                addPDFTextAnnotation(text: pdfTextInput)
                pdfTextInput = ""
            }
        }
        .confirmationDialog("确定删除当前 PDF 页面（第 \(pdfCurrentPageIndex + 1) 页）？", isPresented: $showPDFDeletePageConfirm, titleVisibility: .visible) {
            Button("删除当前页", role: .destructive) {
                deleteCurrentPDFPage()
            }
            Button("取消", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch mode {
        case .loading:
            ProgressView("正在加载文档...")
                .tint(BLEPalette.accentBlue)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .markdown:
            if isEditing {
                VStack(spacing: 0) {
                    markdownQuickToolbar
                    TextEditor(text: $editorText)
                        .font(.system(size: 14, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .background(BLEPalette.innerCard)
                        .foregroundStyle(.white)
                        .padding(10)
                }
            } else if let html = preview?.html {
                NASHTMLWebView(baseURL: URL(string: nasClient.normalizedBaseURL), bodyHTML: html)
            } else {
                ScrollView {
                    Text(editorText)
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            }

        case .plainText:
            if isEditing {
                TextEditor(text: $editorText)
                    .font(.system(size: 14, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .background(BLEPalette.innerCard)
                    .foregroundStyle(.white)
                    .padding(10)
            } else {
                ScrollView {
                    Text(editorText.isEmpty ? "（空文件）" : editorText)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(editorText.isEmpty ? BLEPalette.labelGray : .white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                }
            }

        case .canvas:
            ObsidianCanvasWebView(canvasJSON: rawCanvasJSON)

        case .docx:
            if isEditing, let _ = docxModel {
                DocxBlockEditorView(model: Binding(
                    get: { docxModel ?? DocxDocumentModel(archive: MiniZipArchive(), blocks: []) },
                    set: { docxModel = $0 }
                ))
            } else if isLoadingDocxEditor {
                ProgressView("正在解析 Word 文档结构...")
                    .tint(BLEPalette.accentBlue)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let html = preview?.html {
                NASHTMLWebView(baseURL: URL(string: nasClient.normalizedBaseURL), bodyHTML: html)
            } else {
                fallbackQuickLookView(message: "可点击右上角「编辑」或预览此 Word 文档")
            }

        case .legacyDoc:
            if isEditing {
                if legacyDocFormat == .docxZip, let _ = docxModel {
                    DocxBlockEditorView(model: Binding(
                        get: { docxModel ?? DocxDocumentModel(archive: MiniZipArchive(), blocks: []) },
                        set: { docxModel = $0 }
                    ))
                } else {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(BLEPalette.accentBlue)
                            Text("保存将写入兼容 Word/WPS 的 RTF 格式 .doc，也可另存为标准 .docx")
                                .font(.caption2)
                                .foregroundStyle(BLEPalette.labelGray)
                            Spacer()
                            Button("另存为 .docx") {
                                Task { await saveLegacyDocAsDocx() }
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(BLEPalette.accentBlue)
                            .clipShape(Capsule())
                            .disabled(isSaving)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 8)

                        TextEditor(text: $editorText)
                            .font(.system(size: 14))
                            .scrollContentBackground(.hidden)
                            .background(BLEPalette.innerCard)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .padding(.horizontal, 10)
                            .padding(.bottom, 10)
                    }
                }
            } else if let localDocFileURL {
                LocalOfficeFileWebView(fileURL: localDocFileURL, reloadToken: localDocReloadToken) { extracted in
                    let trimmed = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        legacyDocExtractedText = extracted
                    }
                }
            } else {
                fallbackQuickLookView(message: "正在准备 .doc 预览...")
            }

        case .xlsx:
            if let _ = xlsxWorkbook {
                XlsxSpreadsheetView(
                    workbook: Binding(
                        get: { xlsxWorkbook ?? XlsxWorkbookModel(archive: MiniZipArchive(), sheets: []) },
                        set: { xlsxWorkbook = $0 }
                    ),
                    isEditing: isEditing
                )
            } else {
                fallbackQuickLookView(message: "未能解析 Excel 工作簿，可使用系统 QuickLook 查看")
            }

        case .pdf:
            if let pdfDocument {
                VStack(spacing: 0) {
                    if isEditing {
                        pdfEditorToolbar
                    }
                    PDFViewerEditorContainer(
                        document: pdfDocument,
                        isEditing: isEditing,
                        activeTool: pdfTool,
                        inkColor: pdfInkColor,
                        currentPageIndex: $pdfCurrentPageIndex,
                        pageCount: $pdfPageCount,
                        onInkAnnotationAdded: { pageIdx, annotation in
                            pdfUndoStack.append((pageIdx, annotation))
                        }
                    )
                }
            } else {
                fallbackQuickLookView(message: "未能加载 PDF 文档，可使用系统 QuickLook 查看")
            }

        case .image:
            if let rawURL = preview?.raw_url, let url = nasClient.tokenizedURL(rawURL) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFit()
                    case .failure:
                        Text("图片加载失败").foregroundStyle(Color.red)
                    default:
                        ProgressView().tint(.white)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                fallbackQuickLookView(message: "无法预览此图片")
            }

        case .binary:
            fallbackQuickLookView(message: "此文件支持原生系统预览或分享")
        }
    }

    private var markdownQuickToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                mdSnippetButton("H1", "# ")
                mdSnippetButton("H2", "## ")
                mdSnippetButton("加粗", "****")
                mdSnippetButton("列表", "- ")
                mdSnippetButton("待办", "- [ ] ")
                mdSnippetButton("引用", "> ")
                mdSnippetButton("代码块", "\n```\n\n```\n")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(BLEPalette.sectionCard)
    }

    private func mdSnippetButton(_ title: String, _ snippet: String) -> some View {
        Button(title) {
            editorText += snippet
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.10))
        .clipShape(Capsule())
    }

    private var pdfEditorToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pdfToolChip(icon: "hand.point.up.left", title: "浏览", selected: pdfTool == .none) {
                    pdfTool = .none
                }
                pdfToolChip(icon: "pencil.tip", title: "画笔", selected: pdfTool == .ink) {
                    if pdfInkColor == UIColor.systemYellow.withAlphaComponent(0.38) {
                        pdfInkColor = .systemRed
                    }
                    pdfTool = .ink
                }
                pdfToolChip(icon: "highlighter", title: "荧光笔", selected: pdfTool == .highlighter) {
                    pdfInkColor = UIColor.systemYellow.withAlphaComponent(0.38)
                    pdfTool = .highlighter
                }
                pdfColorDot(color: .systemRed)
                pdfColorDot(color: .systemBlue)
                pdfColorDot(color: .black)

                Divider().frame(height: 18).background(Color.white.opacity(0.2))

                Button {
                    showPDFTextAlert = true
                } label: {
                    Label("加文字", systemImage: "textformat")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.10))
                        .clipShape(Capsule())
                }

                Button {
                    rotateCurrentPDFPage()
                } label: {
                    Label("旋转", systemImage: "rotate.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.10))
                        .clipShape(Capsule())
                }

                if pdfPageCount > 1 {
                    Button {
                        showPDFDeletePageConfirm = true
                    } label: {
                        Label("删页", systemImage: "trash")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.red)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }

                if !pdfUndoStack.isEmpty {
                    Button {
                        undoLastPDFAnnotation()
                    } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color.orange.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(BLEPalette.sectionCard)
    }

    private func pdfToolChip(icon: String, title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(selected ? BLEPalette.accentBlue : Color.white.opacity(0.10))
                .clipShape(Capsule())
        }
    }

    private func pdfColorDot(color: UIColor) -> some View {
        Button {
            pdfInkColor = color
            if pdfTool == .none {
                pdfTool = .ink
            }
        } label: {
            Circle()
                .fill(Color(uiColor: color))
                .frame(width: 20, height: 20)
                .overlay {
                    Circle().stroke(Color.white, lineWidth: pdfInkColor == color ? 2 : 0.5)
                }
        }
    }

    private func fallbackQuickLookView(message: String) -> some View {
        VStack(spacing: 12) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(BLEPalette.labelGray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button("使用系统 QuickLook 预览") {
                Task { await openQuickLook() }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Loading
    private func loadDocument() async {
        mode = .loading
        let ext = fileExt

        // 专项格式优先走原生下载与本地解码
        if ext == ".canvas" {
            do {
                let data = try await nasClient.downloadDocData(relPath: item.rel_path)
                rawCanvasJSON = String(data: data, encoding: .utf8) ?? "{}"
                mode = .canvas
            } catch {
                showStatus(error.localizedDescription, isError: true)
                mode = .binary
            }
            return
        }

        if ext == ".xlsx" {
            do {
                let data = try await nasClient.downloadDocData(relPath: item.rel_path)
                let workbook = try XlsxCodec.load(from: data)
                xlsxWorkbook = workbook
                mode = .xlsx
            } catch {
                showStatus("Excel 解析失败：\(error.localizedDescription)", isError: true)
                mode = .binary
            }
            return
        }

        if ext == ".pdf" {
            do {
                let data = try await nasClient.downloadDocData(relPath: item.rel_path)
                guard let doc = PDFDocument(data: data) else {
                    throw OfficeCodecError.invalidStructure("无法打开 PDF 文件")
                }
                pdfDocument = doc
                pdfPageCount = doc.pageCount
                pdfCurrentPageIndex = 0
                mode = .pdf
            } catch {
                showStatus("PDF 加载失败：\(error.localizedDescription)", isError: true)
                mode = .binary
            }
            return
        }

        if ext == ".doc" {
            do {
                let data = try await nasClient.downloadDocData(relPath: item.rel_path)
                let detected = LegacyDocCodec.detectFormat(data)
                legacyDocFormat = detected
                if detected == .docxZip {
                    docxModel = try? DocxCodec.load(from: data)
                } else {
                    legacyDocExtractedText = LegacyDocCodec.extractText(from: data, format: detected) ?? ""
                }
                let tempURL = try await nasClient.downloadDocToTemp(relPath: item.rel_path, fileName: item.name)
                localDocFileURL = tempURL
                mode = .legacyDoc
            } catch {
                showStatus("DOC 加载失败：\(error.localizedDescription)", isError: true)
                mode = .binary
            }
            return
        }

        // 其余格式（.md / .docx / .txt / 图片 / 通用文本）使用后端预览接口
        do {
            let p = try await nasClient.previewDoc(relPath: item.rel_path)
            preview = p
            if ext == ".md" || ext == ".markdown" || p.kind == "markdown" {
                editorText = p.raw_text ?? ""
                mode = .markdown
            } else if ext == ".docx" || p.kind == "docx" {
                mode = .docx
            } else if p.kind == "image" {
                mode = .image
            } else if p.kind == "text" {
                editorText = p.raw_text ?? ""
                mode = .plainText
            } else if ext == ".txt" {
                let data = try await nasClient.downloadDocData(relPath: item.rel_path)
                editorText = String(data: data, encoding: .utf8)
                    ?? String(decoding: data, as: UTF8.self)
                mode = .plainText
            } else {
                mode = .binary
            }
        } catch {
            showStatus(error.localizedDescription, isError: true)
            mode = .binary
        }
    }

    // MARK: - Edit & Save
    private func enterEditMode() async {
        statusText = nil
        switch mode {
        case .markdown, .plainText:
            if editorText.isEmpty, let raw = preview?.raw_text {
                editorText = raw
            }
            isEditing = true

        case .docx:
            isLoadingDocxEditor = true
            defer { isLoadingDocxEditor = false }
            do {
                let data = try await nasClient.downloadDocData(relPath: item.rel_path)
                docxModel = try DocxCodec.load(from: data)
                isEditing = true
            } catch {
                showStatus("进入 Word 编辑失败：\(error.localizedDescription)", isError: true)
            }

        case .legacyDoc:
            if legacyDocFormat == .docxZip {
                if docxModel == nil {
                    if let data = try? await nasClient.downloadDocData(relPath: item.rel_path) {
                        docxModel = try? DocxCodec.load(from: data)
                    }
                }
            } else {
                editorText = legacyDocExtractedText
            }
            isEditing = true

        case .xlsx:
            isEditing = true

        case .pdf:
            pdfTool = .none
            isEditing = true

        default:
            break
        }
    }

    private func cancelEditing() {
        isEditing = false
        pdfTool = .none
        if mode == .markdown || mode == .plainText {
            editorText = preview?.raw_text ?? editorText
        }
    }

    private func saveCurrentDoc() async {
        isSaving = true
        defer { isSaving = false }

        do {
            switch mode {
            case .markdown, .plainText:
                try await nasClient.saveDocText(relPath: item.rel_path, content: editorText)
                isEditing = false
                if let p = try? await nasClient.previewDoc(relPath: item.rel_path) {
                    preview = p
                    editorText = p.raw_text ?? editorText
                }
                showStatus("已同步保存到香橙派")
                onChanged()

            case .docx:
                guard let model = docxModel else { return }
                let updatedData = try DocxCodec.save(model: model)
                try await nasClient.saveDocData(
                    relPath: item.rel_path,
                    data: updatedData,
                    contentType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
                )
                isEditing = false
                preview = try? await nasClient.previewDoc(relPath: item.rel_path)
                showStatus("已无损保存 .docx 到香橙派")
                onChanged()

            case .legacyDoc:
                if legacyDocFormat == .docxZip, let model = docxModel {
                    let updatedData = try DocxCodec.save(model: model)
                    try await nasClient.saveDocData(
                        relPath: item.rel_path,
                        data: updatedData,
                        contentType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
                    )
                } else {
                    let rtfData = try LegacyDocCodec.encodeAsWordCompatibleRTF(text: editorText)
                    try await nasClient.saveDocData(
                        relPath: item.rel_path,
                        data: rtfData,
                        contentType: "application/rtf"
                    )
                    legacyDocExtractedText = editorText
                    if let localURL = localDocFileURL {
                        try? rtfData.write(to: localURL, options: .atomic)
                    }
                }
                isEditing = false
                if let url = try? await nasClient.downloadDocToTemp(relPath: item.rel_path, fileName: item.name) {
                    localDocFileURL = url
                }
                localDocReloadToken += 1
                showStatus("已保存 .doc 到香橙派（兼容 Word/WPS）")
                onChanged()

            case .xlsx:
                guard let workbook = xlsxWorkbook else { return }
                let updatedData = try XlsxCodec.save(workbook: workbook)
                try await nasClient.saveDocData(
                    relPath: item.rel_path,
                    data: updatedData,
                    contentType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                )
                xlsxWorkbook = try? XlsxCodec.load(from: updatedData)
                isEditing = false
                showStatus("已无损保存 Excel 表格到香橙派")
                onChanged()

            case .pdf:
                guard let pdfDocument, let data = pdfDocument.dataRepresentation() else {
                    throw OfficeCodecError.encodingFailed
                }
                try await nasClient.saveDocData(
                    relPath: item.rel_path,
                    data: data,
                    contentType: "application/pdf"
                )
                pdfUndoStack.removeAll()
                pdfTool = .none
                isEditing = false
                showStatus("已保存 PDF 批注与修改到香橙派")
                onChanged()

            default:
                break
            }
        } catch {
            showStatus("保存失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func saveLegacyDocAsDocx() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let docxData = try DocxCodec.createSimpleDocx(fromText: editorText)
            let dir = (item.rel_path as NSString).deletingLastPathComponent
            let baseName = ((item.name as NSString).deletingPathExtension)
            let newName = "\(baseName).docx"
            let newRel = dir.isEmpty ? newName : "\(dir)/\(newName)"
            try await nasClient.saveDocData(
                relPath: newRel,
                data: docxData,
                contentType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            )
            showStatus("已另存为 \(newName)")
            onChanged()
        } catch {
            showStatus("另存为 .docx 失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - PDF Editing Helpers
    private func addPDFTextAnnotation(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let pdfDocument, let page = pdfDocument.page(at: pdfCurrentPageIndex) else {
            return
        }
        let media = page.bounds(for: .mediaBox)
        let width = min(max(120, CGFloat(trimmed.count) * 14 + 28), max(140, media.width - 60))
        let height: CGFloat = 34
        let originX = media.midX - width / 2
        let originY = media.midY - height / 2
        let annotation = PDFAnnotation(
            bounds: CGRect(x: originX, y: originY, width: width, height: height),
            forType: .freeText,
            withProperties: nil
        )
        annotation.contents = trimmed
        annotation.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        annotation.fontColor = pdfInkColor == .yellow ? .black : pdfInkColor
        annotation.color = UIColor(white: 1.0, alpha: 0.85)
        page.addAnnotation(annotation)
        pdfUndoStack.append((pdfCurrentPageIndex, annotation))
    }

    private func rotateCurrentPDFPage() {
        guard let pdfDocument, let page = pdfDocument.page(at: pdfCurrentPageIndex) else { return }
        page.rotation = (page.rotation + 90) % 360
        showStatus("已旋转第 \(pdfCurrentPageIndex + 1) 页，点「保存」写回")
    }

    private func deleteCurrentPDFPage() {
        guard let pdfDocument, pdfDocument.pageCount > 1 else { return }
        pdfDocument.removePage(at: pdfCurrentPageIndex)
        pdfPageCount = pdfDocument.pageCount
        pdfCurrentPageIndex = min(pdfCurrentPageIndex, max(0, pdfPageCount - 1))
        pdfUndoStack.removeAll()
        showStatus("已删除该页，点「保存」写回")
    }

    private func undoLastPDFAnnotation() {
        guard let last = pdfUndoStack.popLast(),
              let pdfDocument,
              let page = pdfDocument.page(at: last.pageIndex) else { return }
        page.removeAnnotation(last.annotation)
    }

    // MARK: - QuickLook & Share (Fixed eye-icon toggle loop)
    private func openQuickLook() async {
        guard !isOpeningQuickLook else { return }
        if quickLookItem != nil {
            quickLookItem = nil
            return
        }
        isOpeningQuickLook = true
        defer { isOpeningQuickLook = false }
        do {
            let local = try await nasClient.downloadDocToTemp(relPath: item.rel_path, fileName: item.name)
            quickLookItem = QuickLookWrapper(url: local)
        } catch {
            showStatus("无法打开系统预览：\(error.localizedDescription)", isError: true)
        }
    }

    private func shareFile() async {
        do {
            let local = try await nasClient.downloadDocToTemp(relPath: item.rel_path, fileName: item.name)
            shareURL = local
            showShare = true
        } catch {
            showStatus("分享下载失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func showStatus(_ message: String, isError: Bool = false) {
        statusText = message
        statusIsError = isError
    }
}

// MARK: - QuickLook Wrapper & Sheet
struct QuickLookWrapper: Identifiable {
    let id = UUID()
    let url: URL
}

struct QuickLookPreviewSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            QuickLookPreviewController(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") {
                            dismiss()
                        }
                    }
                }
        }
        .preferredColorScheme(.dark)
    }
}

private struct QuickLookPreviewController: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        return ql
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {
        context.coordinator.url = url
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

// MARK: - HTML WebView (Fixed redundant reload loop with cache)
struct NASHTMLWebView: UIViewRepresentable {
    let baseURL: URL?
    let bodyHTML: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastHTML == bodyHTML && context.coordinator.lastBaseURL == baseURL {
            return
        }
        context.coordinator.lastHTML = bodyHTML
        context.coordinator.lastBaseURL = baseURL

        let fullHTML = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=3.0" />
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #0b0e16; color: #f1f4fa; padding: 14px; line-height: 1.7; font-size: 15px; }
          img { max-width: 100%; height: auto; border-radius: 10px; margin: 10px 0; }
          pre { background: #141824; padding: 10px; border-radius: 8px; overflow-x: auto; font-size: 13px; }
          code { background: rgba(255,255,255,0.1); padding: 2px 5px; border-radius: 4px; }
          table { width: 100%; border-collapse: collapse; margin: 10px 0; }
          th, td { border: 1px solid rgba(255,255,255,0.18); padding: 6px 8px; font-size: 13px; text-align: left; }
          th { background: rgba(76,130,252,0.22); }
          blockquote { border-left: 3px solid #4c82fc; padding-left: 10px; color: #9aa3b8; margin: 8px 0; }
        </style>
        </head>
        <body>\(bodyHTML)</body>
        </html>
        """
        uiView.loadHTMLString(fullHTML, baseURL: baseURL)
    }

    final class Coordinator {
        var lastHTML: String?
        var lastBaseURL: URL?
    }
}

// MARK: - Local Office File WebView (for native .doc viewing + Unicode text extraction)
private struct LocalOfficeFileWebView: UIViewRepresentable {
    let fileURL: URL
    let reloadToken: Int
    let onTextExtracted: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTextExtracted: onTextExtracted)
    }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.navigationDelegate = context.coordinator
        web.backgroundColor = .white
        web.scrollView.backgroundColor = .white
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.loadedURL == fileURL && context.coordinator.loadedToken == reloadToken {
            return
        }
        context.coordinator.loadedURL = fileURL
        context.coordinator.loadedToken = reloadToken
        let accessDir = fileURL.deletingLastPathComponent()
        uiView.loadFileURL(fileURL, allowingReadAccessTo: accessDir)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedURL: URL?
        var loadedToken: Int = -1
        let onTextExtracted: (String) -> Void

        init(onTextExtracted: @escaping (String) -> Void) {
            self.onTextExtracted = onTextExtracted
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript("document.body ? document.body.innerText : ''") { [weak self] result, _ in
                if let text = result as? String, !text.isEmpty {
                    DispatchQueue.main.async {
                        self?.onTextExtracted(text)
                    }
                }
            }
        }
    }
}

// MARK: - Obsidian .canvas Viewer (View Only, pan / pinch zoom / groups / edges / Markdown cards)
private struct ObsidianCanvasWebView: UIViewRepresentable {
    let canvasJSON: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1)
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastJSON == canvasJSON {
            return
        }
        context.coordinator.lastJSON = canvasJSON
        let b64 = Data(canvasJSON.utf8).base64EncodedString()
        let html = """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="UTF-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
        <style>
          * { box-sizing: border-box; margin: 0; padding: 0; -webkit-user-select: text; }
          html, body {
            width: 100%; height: 100%; overflow: hidden;
            background-color: #0e1118;
            background-image: radial-gradient(rgba(255,255,255,0.11) 1px, transparent 1px);
            background-size: 24px 24px;
            font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif;
            color: #eef1f7;
            touch-action: none;
          }
          #viewport { position: relative; width: 100%; height: 100%; overflow: hidden; }
          #stage { position: absolute; left: 0; top: 0; transform-origin: 0 0; }
          svg#edges { position: absolute; left: 0; top: 0; overflow: visible; pointer-events: none; }
          .node {
            position: absolute;
            border-radius: 10px;
            border: 1.5px solid #424b60;
            background: #1a2030;
            box-shadow: 0 8px 24px rgba(0,0,0,0.4);
            overflow: hidden;
            display: flex;
            flex-direction: column;
          }
          .node.group {
            background: rgba(255,255,255,0.03);
            border-style: dashed;
            box-shadow: none;
            z-index: 1;
          }
          .group-label {
            position: absolute;
            top: -26px;
            left: 2px;
            font-size: 13px;
            font-weight: 600;
            color: #cfd6e6;
            white-space: nowrap;
            background: rgba(14,17,24,0.85);
            padding: 2px 8px;
            border-radius: 6px;
          }
          .node.card { z-index: 3; padding: 12px 14px; }
          .node-text { font-size: 14px; line-height: 1.55; overflow: auto; word-break: break-word; }
          .node-text h1 { font-size: 18px; margin-bottom: 6px; }
          .node-text h2 { font-size: 16px; margin-bottom: 5px; }
          .node-text h3 { font-size: 14px; margin-bottom: 4px; }
          .node-text p { margin-bottom: 5px; }
          .node-text code { background: rgba(255,255,255,0.12); padding: 1px 4px; border-radius: 4px; font-size: 12px; }
          .node-text a { color: #6aa4ff; }
          .badge-row { display: flex; align-items: center; gap: 6px; margin-bottom: 6px; font-size: 11px; color: #9fb0d0; font-weight: 600; }
          .edge-label {
            position: absolute;
            transform: translate(-50%, -50%);
            background: #171c28;
            border: 1px solid rgba(255,255,255,0.2);
            color: #e8edf8;
            font-size: 12px;
            padding: 2px 8px;
            border-radius: 999px;
            white-space: nowrap;
            z-index: 4;
            pointer-events: none;
          }
          #fit-btn {
            position: fixed;
            right: 14px;
            bottom: 18px;
            z-index: 20;
            border: 1px solid rgba(255,255,255,0.24);
            background: rgba(24,30,44,0.88);
            color: #ffffff;
            font-size: 12px;
            font-weight: 600;
            padding: 8px 14px;
            border-radius: 999px;
            backdrop-filter: blur(8px);
          }
          #info-bar {
            position: fixed;
            left: 14px;
            bottom: 18px;
            z-index: 20;
            font-size: 11px;
            color: #9ba6bc;
            background: rgba(14,17,24,0.75);
            padding: 6px 10px;
            border-radius: 999px;
            border: 1px solid rgba(255,255,255,0.12);
          }
          .empty-msg {
            position: fixed; inset: 0; display: flex; align-items: center; justify-content: center;
            color: #9ba6bc; font-size: 14px; text-align: center; padding: 24px;
          }
        </style>
        </head>
        <body>
          <div id="viewport">
            <div id="stage">
              <svg id="edges"></svg>
            </div>
          </div>
          <div id="info-bar">只读画布 · 单指拖动 / 双指缩放</div>
          <button id="fit-btn" type="button">适应画布</button>
          <script>
            (function () {
              const COLORS = {
                "1": "#fb464c",
                "2": "#e9973f",
                "3": "#e0de71",
                "4": "#44cf6e",
                "5": "#53dfdd",
                "6": "#a882ff"
              };
              function resolveColor(c) {
                if (!c) return "#4c82fc";
                if (COLORS[String(c)]) return COLORS[String(c)];
                return String(c);
              }
              function esc(s) {
                return String(s || "")
                  .replace(/&/g, "&amp;")
                  .replace(/</g, "&lt;")
                  .replace(/>/g, "&gt;")
                  .replace(/"/g, "&quot;");
              }
              function renderMiniMarkdown(src) {
                const lines = String(src || "").replace(/\\r/g, "").split("\\n");
                return lines.map(function (line) {
                  let s = esc(line);
                  s = s.replace(/`([^`]+)`/g, "<code>$1</code>");
                  s = s.replace(/\\*\\*([^*]+)\\*\\*/g, "<strong>$1</strong>");
                  s = s.replace(/\\[([^\\]]+)\\]\\((https?:\\/\\/[^\\s)]+)\\)/g, '<a href="$2">$1</a>');
                  if (s.startsWith("### ")) return "<h3>" + s.slice(4) + "</h3>";
                  if (s.startsWith("## ")) return "<h2>" + s.slice(3) + "</h2>";
                  if (s.startsWith("# ")) return "<h1>" + s.slice(2) + "</h1>";
                  if (s.startsWith("- ")) return "<p>• " + s.slice(2) + "</p>";
                  if (!s.trim()) return "<p>&nbsp;</p>";
                  return "<p>" + s + "</p>";
                }).join("");
              }

              function decodeB64UTF8(b64) {
                const bin = atob(b64);
                const bytes = new Uint8Array(bin.length);
                for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
                return new TextDecoder("utf-8").decode(bytes);
              }

              let data;
              try {
                data = JSON.parse(decodeB64UTF8("\(b64)"));
              } catch (e) {
                document.body.innerHTML = '<div class="empty-msg">Canvas JSON 解析失败：' + esc(e.message) + '</div>';
                return;
              }

              const nodes = Array.isArray(data.nodes) ? data.nodes : [];
              const edges = Array.isArray(data.edges) ? data.edges : [];
              const stage = document.getElementById("stage");
              const svg = document.getElementById("edges");
              const info = document.getElementById("info-bar");
              info.textContent = "只读画布 · " + nodes.length + " 节点 · " + edges.length + " 连线";

              if (!nodes.length) {
                stage.innerHTML = "";
                const em = document.createElement("div");
                em.className = "empty-msg";
                em.textContent = "此 Canvas 画布暂无节点";
                document.body.appendChild(em);
                return;
              }

              let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
              const nodeMap = {};
              nodes.forEach(function (n) {
                nodeMap[n.id] = n;
                const x = Number(n.x) || 0, y = Number(n.y) || 0;
                const w = Number(n.width) || 220, h = Number(n.height) || 120;
                minX = Math.min(minX, x);
                minY = Math.min(minY, y);
                maxX = Math.max(maxX, x + w);
                maxY = Math.max(maxY, y + h);
              });

              const sortedNodes = nodes.slice().sort(function (a, b) {
                return (a.type === "group" ? 0 : 1) - (b.type === "group" ? 0 : 1);
              });

              sortedNodes.forEach(function (n) {
                const el = document.createElement("div");
                const color = resolveColor(n.color);
                const x = Number(n.x) || 0, y = Number(n.y) || 0;
                const w = Number(n.width) || 220, h = Number(n.height) || 120;
                el.style.left = x + "px";
                el.style.top = y + "px";
                el.style.width = w + "px";
                el.style.height = h + "px";

                if (n.type === "group") {
                  el.className = "node group";
                  el.style.borderColor = color;
                  el.style.background = color + "14";
                  if (n.label) {
                    const lbl = document.createElement("div");
                    lbl.className = "group-label";
                    lbl.textContent = n.label;
                    lbl.style.color = color;
                    el.appendChild(lbl);
                  }
                } else {
                  el.className = "node card";
                  el.style.borderColor = color;
                  let inner = "";
                  if (n.type === "file") {
                    const sub = n.subpath ? " · " + esc(n.subpath) : "";
                    inner = '<div class="badge-row">📄 文件卡片</div><div class="node-text"><strong>' + esc(n.file || "") + '</strong><p style="color:#9aa8c4;font-size:12px;">' + sub + '</p></div>';
                  } else if (n.type === "link") {
                    const url = esc(n.url || "");
                    inner = '<div class="badge-row">🔗 网页链接</div><div class="node-text"><a href="' + url + '">' + url + '</a></div>';
                  } else {
                    inner = '<div class="node-text">' + renderMiniMarkdown(n.text || "") + '</div>';
                  }
                  el.innerHTML = inner;
                }
                stage.appendChild(el);
              });

              function anchor(n, side) {
                const x = Number(n.x) || 0, y = Number(n.y) || 0;
                const w = Number(n.width) || 220, h = Number(n.height) || 120;
                if (side === "top") return { x: x + w / 2, y: y, dx: 0, dy: -1 };
                if (side === "bottom") return { x: x + w / 2, y: y + h, dx: 0, dy: 1 };
                if (side === "left") return { x: x, y: y + h / 2, dx: -1, dy: 0 };
                return { x: x + w, y: y + h / 2, dx: 1, dy: 0 };
              }
              function bestSide(fromNode, toNode) {
                const fx = (Number(fromNode.x) || 0) + (Number(fromNode.width) || 220) / 2;
                const fy = (Number(fromNode.y) || 0) + (Number(fromNode.height) || 120) / 2;
                const tx = (Number(toNode.x) || 0) + (Number(toNode.width) || 220) / 2;
                const ty = (Number(toNode.y) || 0) + (Number(toNode.height) || 120) / 2;
                const dx = tx - fx, dy = ty - fy;
                if (Math.abs(dx) >= Math.abs(dy)) return dx >= 0 ? "right" : "left";
                return dy >= 0 ? "bottom" : "top";
              }

              const svgNS = "http://www.w3.org/2000/svg";
              const defs = document.createElementNS(svgNS, "defs");
              svg.appendChild(defs);

              edges.forEach(function (e, idx) {
                const fromN = nodeMap[e.fromNode];
                const toN = nodeMap[e.toNode];
                if (!fromN || !toN) return;
                const c = e.color ? resolveColor(e.color) : "#8b98b8";
                const fs = e.fromSide || bestSide(fromN, toN);
                const ts = e.toSide || bestSide(toN, fromN);
                const p1 = anchor(fromN, fs);
                const p2 = anchor(toN, ts);
                const dist = Math.max(40, Math.min(180, Math.hypot(p2.x - p1.x, p2.y - p1.y) * 0.45));
                const cp1x = p1.x + p1.dx * dist, cp1y = p1.y + p1.dy * dist;
                const cp2x = p2.x + p2.dx * dist, cp2y = p2.y + p2.dy * dist;

                const markerId = "arrow-" + idx;
                const marker = document.createElementNS(svgNS, "marker");
                marker.setAttribute("id", markerId);
                marker.setAttribute("viewBox", "0 0 10 10");
                marker.setAttribute("refX", "8");
                marker.setAttribute("refY", "5");
                marker.setAttribute("markerWidth", "6");
                marker.setAttribute("markerHeight", "6");
                marker.setAttribute("orient", "auto-start-reverse");
                const poly = document.createElementNS(svgNS, "path");
                poly.setAttribute("d", "M 0 0 L 10 5 L 0 10 z");
                poly.setAttribute("fill", c);
                marker.appendChild(poly);
                defs.appendChild(marker);

                const path = document.createElementNS(svgNS, "path");
                path.setAttribute("d", "M " + p1.x + " " + p1.y + " C " + cp1x + " " + cp1y + ", " + cp2x + " " + cp2y + ", " + p2.x + " " + p2.y);
                path.setAttribute("fill", "none");
                path.setAttribute("stroke", c);
                path.setAttribute("stroke-width", "2.2");
                if (e.toEnd !== "none") path.setAttribute("marker-end", "url(#" + markerId + ")");
                if (e.fromEnd === "arrow") path.setAttribute("marker-start", "url(#" + markerId + ")");
                svg.appendChild(path);

                if (e.label) {
                  const mx = 0.125 * p1.x + 0.375 * cp1x + 0.375 * cp2x + 0.125 * p2.x;
                  const my = 0.125 * p1.y + 0.375 * cp1y + 0.375 * cp2y + 0.125 * p2.y;
                  const lbl = document.createElement("div");
                  lbl.className = "edge-label";
                  lbl.textContent = e.label;
                  lbl.style.left = mx + "px";
                  lbl.style.top = my + "px";
                  stage.appendChild(lbl);
                }
              });

              // Pan & Pinch Zoom
              let scale = 1, tx = 0, ty = 0;
              function applyTransform() {
                stage.style.transform = "translate(" + tx + "px, " + ty + "px) scale(" + scale + ")";
              }
              function fitView() {
                const vw = window.innerWidth, vh = window.innerHeight;
                const pad = 64;
                const bw = Math.max(100, maxX - minX + pad * 2);
                const bh = Math.max(100, maxY - minY + pad * 2);
                scale = Math.max(0.15, Math.min(1.6, Math.min(vw / bw, vh / bh)));
                const cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
                tx = vw / 2 - cx * scale;
                ty = vh / 2 - cy * scale;
                applyTransform();
              }
              fitView();
              document.getElementById("fit-btn").addEventListener("click", fitView);

              const vp = document.getElementById("viewport");
              let dragging = false, lastX = 0, lastY = 0;
              let lastPinchDist = 0, lastMidX = 0, lastMidY = 0;
              vp.addEventListener("touchstart", function (ev) {
                if (ev.touches.length === 1) {
                  dragging = true;
                  lastX = ev.touches[0].clientX;
                  lastY = ev.touches[0].clientY;
                } else if (ev.touches.length === 2) {
                  dragging = false;
                  const a = ev.touches[0], b = ev.touches[1];
                  lastPinchDist = Math.hypot(b.clientX - a.clientX, b.clientY - a.clientY);
                  lastMidX = (a.clientX + b.clientX) / 2;
                  lastMidY = (a.clientY + b.clientY) / 2;
                }
              }, { passive: false });
              vp.addEventListener("touchmove", function (ev) {
                ev.preventDefault();
                if (ev.touches.length === 1 && dragging) {
                  const nx = ev.touches[0].clientX, ny = ev.touches[0].clientY;
                  tx += nx - lastX;
                  ty += ny - lastY;
                  lastX = nx; lastY = ny;
                  applyTransform();
                } else if (ev.touches.length === 2) {
                  const a = ev.touches[0], b = ev.touches[1];
                  const dist = Math.hypot(b.clientX - a.clientX, b.clientY - a.clientY);
                  const midX = (a.clientX + b.clientX) / 2;
                  const midY = (a.clientY + b.clientY) / 2;
                  if (lastPinchDist > 0) {
                    const factor = dist / lastPinchDist;
                    const nextScale = Math.max(0.12, Math.min(3.5, scale * factor));
                    const ratio = nextScale / scale;
                    tx = midX - (midX - tx) * ratio + (midX - lastMidX);
                    ty = midY - (midY - ty) * ratio + (midY - lastMidY);
                    scale = nextScale;
                    applyTransform();
                  }
                  lastPinchDist = dist; lastMidX = midX; lastMidY = midY;
                }
              }, { passive: false });
              vp.addEventListener("touchend", function () {
                dragging = false;
                lastPinchDist = 0;
              });
            })();
          </script>
        </body>
        </html>
        """
        uiView.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator {
        var lastJSON: String?
    }
}

// MARK: - DOCX Block Editor
private struct DocxBlockEditorView: View {
    @Binding var model: DocxDocumentModel

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(Array(model.blocks.enumerated()), id: \.element.id) { idx, block in
                    switch block {
                    case .paragraph(let p):
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(p.styleLabel)
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(BLEPalette.accentBlue.opacity(0.22))
                                    .foregroundStyle(BLEPalette.accentBlue)
                                    .clipShape(Capsule())

                                if p.hasEmbeddedMedia {
                                    Label("含内嵌图片（保存时保留）", systemImage: "photo")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Color.green)
                                }

                                Spacer()

                                if p.bodyChildIndex != nil || model.blocks.count > 1 {
                                    Button(role: .destructive) {
                                        deleteBlock(at: idx)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption2)
                                            .foregroundStyle(Color.red.opacity(0.8))
                                    }
                                }
                            }

                            TextField("输入段落内容...", text: paragraphBinding(index: idx), axis: .vertical)
                                .font(.system(size: 14))
                                .foregroundStyle(.white)
                                .padding(10)
                                .background(BLEPalette.innerCard)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .padding(12)
                        .background(BLEPalette.sectionCard)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    case .table(let t):
                        VStack(alignment: .leading, spacing: 8) {
                            Text("表格（\(t.rows.count) 行）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.orange)

                            ScrollView(.horizontal, showsIndicators: true) {
                                VStack(spacing: 4) {
                                    ForEach(0..<t.rows.count, id: \.self) { r in
                                        HStack(spacing: 4) {
                                            ForEach(0..<t.rows[r].count, id: \.self) { c in
                                                TextField(
                                                    "",
                                                    text: tableCellBinding(blockIndex: idx, row: r, col: c),
                                                    axis: .vertical
                                                )
                                                .font(.system(size: 12))
                                                .foregroundStyle(.white)
                                                .padding(6)
                                                .frame(width: 112, alignment: .leading)
                                                .background(r == 0 ? BLEPalette.accentBlue.opacity(0.18) : BLEPalette.innerCard)
                                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .background(BLEPalette.sectionCard)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                Button {
                    model.blocks.append(
                        .paragraph(
                            DocxParagraphData(
                                id: UUID(),
                                bodyChildIndex: nil,
                                styleLabel: "新增段落",
                                text: "",
                                hasEmbeddedMedia: false,
                                isModified: true
                            )
                        )
                    )
                } label: {
                    Label("新增段落", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BLEPalette.accentBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(BLEPalette.sectionCard)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(12)
        }
    }

    private func paragraphBinding(index: Int) -> Binding<String> {
        Binding(
            get: {
                guard index < model.blocks.count, case .paragraph(let p) = model.blocks[index] else { return "" }
                return p.text
            },
            set: { newVal in
                guard index < model.blocks.count, case .paragraph(var p) = model.blocks[index] else { return }
                p.text = newVal
                p.isModified = true
                model.blocks[index] = .paragraph(p)
            }
        )
    }

    private func tableCellBinding(blockIndex: Int, row: Int, col: Int) -> Binding<String> {
        Binding(
            get: {
                guard blockIndex < model.blocks.count,
                      case .table(let t) = model.blocks[blockIndex],
                      row < t.rows.count,
                      col < t.rows[row].count else { return "" }
                return t.rows[row][col]
            },
            set: { newVal in
                guard blockIndex < model.blocks.count,
                      case .table(var t) = model.blocks[blockIndex],
                      row < t.rows.count,
                      col < t.rows[row].count else { return }
                t.rows[row][col] = newVal
                t.isModified = true
                model.blocks[blockIndex] = .table(t)
            }
        )
    }

    private func deleteBlock(at index: Int) {
        guard index < model.blocks.count else { return }
        if case .paragraph(let p) = model.blocks[index], let bIdx = p.bodyChildIndex {
            model.deletedBodyIndices.insert(bIdx)
        }
        model.blocks.remove(at: index)
    }
}

// MARK: - XLSX Multi-Sheet Spreadsheet Viewer & Editor
private struct XlsxSpreadsheetView: View {
    @Binding var workbook: XlsxWorkbookModel
    let isEditing: Bool

    @State private var selectedSheetIndex = 0
    @State private var selectedCoord: XlsxCellCoord?
    @State private var cellDraftText = ""

    private let colWidth: CGFloat = 104
    private let rowHeaderWidth: CGFloat = 44
    private let rowHeight: CGFloat = 34

    private var activeSheetIndex: Int {
        min(max(0, selectedSheetIndex), max(0, workbook.sheets.count - 1))
    }

    private var activeSheet: XlsxSheet? {
        guard !workbook.sheets.isEmpty else { return nil }
        return workbook.sheets[activeSheetIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            // 工作表标签栏
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(workbook.sheets.enumerated()), id: \.element.id) { idx, sheet in
                        Button {
                            commitCurrentDraftIfNeeded()
                            selectedSheetIndex = idx
                            selectedCoord = nil
                            cellDraftText = ""
                        } label: {
                            Text(sheet.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(idx == activeSheetIndex ? .white : BLEPalette.labelGray)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(idx == activeSheetIndex ? BLEPalette.accentBlue : Color.white.opacity(0.08))
                                .clipShape(Capsule())
                        }
                    }

                    if isEditing {
                        Button("+ 行") {
                            guard !workbook.sheets.isEmpty else { return }
                            workbook.sheets[activeSheetIndex].rowCount += 1
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.16))
                        .clipShape(Capsule())

                        Button("+ 列") {
                            guard !workbook.sheets.isEmpty else { return }
                            workbook.sheets[activeSheetIndex].colCount += 1
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.16))
                        .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(BLEPalette.sectionCard)

            // 编辑模式顶部单元格编辑栏
            if isEditing {
                HStack(spacing: 8) {
                    Text(selectedCoord?.reference ?? "选择单元格")
                        .font(.caption.weight(.bold).monospaced())
                        .foregroundStyle(BLEPalette.accentBlue)
                        .frame(minWidth: 58)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(BLEPalette.innerCard)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    TextField("输入数值、文本或 =公式...", text: $cellDraftText)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(BLEPalette.innerCard)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .disabled(selectedCoord == nil)
                        .onSubmit {
                            commitCurrentDraftIfNeeded()
                        }

                    Button("应用") {
                        commitCurrentDraftIfNeeded()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(selectedCoord == nil ? Color.gray : BLEPalette.accentBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .disabled(selectedCoord == nil)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.35))
            }

            // 双向可滚动表格
            if let sheet = activeSheet {
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // 列标题行
                        HStack(spacing: 0) {
                            Text("")
                                .frame(width: rowHeaderWidth, height: 28)
                                .background(Color.white.opacity(0.08))
                                .border(Color.white.opacity(0.12), width: 0.5)

                            ForEach(0..<sheet.colCount, id: \.self) { col in
                                Text(XlsxCellCoord.columnName(for: col))
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(BLEPalette.labelGray)
                                    .frame(width: colWidth, height: 28)
                                    .background(Color.white.opacity(0.08))
                                    .border(Color.white.opacity(0.12), width: 0.5)
                            }
                        }

                        // 数据行
                        ForEach(0..<sheet.rowCount, id: \.self) { row in
                            HStack(spacing: 0) {
                                Text("\(row + 1)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(BLEPalette.labelGray)
                                    .frame(width: rowHeaderWidth, height: rowHeight)
                                    .background(Color.white.opacity(0.06))
                                    .border(Color.white.opacity(0.10), width: 0.5)

                                ForEach(0..<sheet.colCount, id: \.self) { col in
                                    let coord = XlsxCellCoord(row: row, col: col)
                                    let isSelected = (selectedCoord == coord)
                                    let val = sheet.cellText(row: row, col: col)

                                    Text(val)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .frame(width: colWidth, height: rowHeight, alignment: .leading)
                                        .padding(.horizontal, 6)
                                        .background(
                                            isSelected
                                            ? BLEPalette.accentBlue.opacity(0.32)
                                            : (row % 2 == 0 ? BLEPalette.innerCard.opacity(0.65) : BLEPalette.background)
                                        )
                                        .border(
                                            isSelected ? BLEPalette.accentBlue : Color.white.opacity(0.10),
                                            width: isSelected ? 1.5 : 0.5
                                        )
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            commitCurrentDraftIfNeeded()
                                            selectedCoord = coord
                                            cellDraftText = sheet.editableText(row: row, col: col)
                                        }
                                }
                            }
                        }
                    }
                    .padding(6)
                }
            }
        }
        .onChange(of: isEditing) { _, nowEditing in
            if !nowEditing {
                commitCurrentDraftIfNeeded()
            }
        }
    }

    private func commitCurrentDraftIfNeeded() {
        guard let coord = selectedCoord, !workbook.sheets.isEmpty else { return }
        let current = workbook.sheets[activeSheetIndex].editableText(row: coord.row, col: coord.col)
        if cellDraftText != current {
            workbook.sheets[activeSheetIndex].setCell(row: coord.row, col: coord.col, rawInput: cellDraftText)
        }
    }
}

// MARK: - PDF Viewer & Annotation Editor (PDFKit)
enum PDFAnnotationTool: Equatable {
    case none
    case ink
    case highlighter
}

private struct PDFViewerEditorContainer: View {
    let document: PDFDocument
    let isEditing: Bool
    let activeTool: PDFAnnotationTool
    let inkColor: UIColor
    @Binding var currentPageIndex: Int
    @Binding var pageCount: Int
    let onInkAnnotationAdded: (Int, PDFAnnotation) -> Void

    @State private var pdfViewRef: PDFView?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            PDFKitRepresentableView(
                document: document,
                currentPageIndex: $currentPageIndex,
                pageCount: $pageCount,
                onPDFViewReady: { pdfViewRef = $0 }
            )

            if isEditing && (activeTool == .ink || activeTool == .highlighter) {
                PDFInkDrawingOverlay(
                    lineWidth: activeTool == .highlighter ? 16 : 3,
                    strokeColor: inkColor
                ) { screenPoints in
                    addInkStroke(screenPoints: screenPoints)
                }
            }

            if pageCount > 0 {
                Text("第 \(currentPageIndex + 1) / \(pageCount) 页")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.68))
                    .clipShape(Capsule())
                    .padding(14)
                    .allowsHitTesting(false)
            }
        }
    }

    private func addInkStroke(screenPoints: [CGPoint]) {
        guard screenPoints.count >= 2, let pdfView = pdfViewRef else { return }
        let startPt = screenPoints[0]
        guard let page = pdfView.page(for: startPt, nearest: true) else { return }

        let pagePoints = screenPoints.map { pdfView.convert($0, to: page) }
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for pt in pagePoints {
            minX = min(minX, pt.x)
            minY = min(minY, pt.y)
            maxX = max(maxX, pt.x)
            maxY = max(maxY, pt.y)
        }

        let lineWidth: CGFloat = activeTool == .highlighter ? 14 : 2.8
        let pad = lineWidth + 4
        let strokeBounds = CGRect(
            x: minX - pad,
            y: minY - pad,
            width: max(12, maxX - minX + pad * 2),
            height: max(12, maxY - minY + pad * 2)
        )

        // PDFAnnotation ink path 坐标需相对于 annotation.bounds.origin 平移
        let path = UIBezierPath()
        for (idx, pt) in pagePoints.enumerated() {
            let localPt = CGPoint(x: pt.x - strokeBounds.origin.x, y: pt.y - strokeBounds.origin.y)
            if idx == 0 {
                path.move(to: localPt)
            } else {
                path.addLine(to: localPt)
            }
        }

        let border = PDFBorder()
        border.lineWidth = lineWidth

        let annotation = PDFAnnotation(bounds: strokeBounds, forType: .ink, withProperties: nil)
        annotation.color = inkColor
        annotation.border = border
        annotation.add(path)
        page.addAnnotation(annotation)

        let pageIdx = document.index(for: page)
        onInkAnnotationAdded(pageIdx, annotation)
    }
}

private struct PDFKitRepresentableView: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPageIndex: Int
    @Binding var pageCount: Int
    let onPDFViewReady: (PDFView) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(currentPageIndex: $currentPageIndex, pageCount: $pageCount)
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1)
        view.document = document
        context.coordinator.observe(view)
        DispatchQueue.main.async {
            pageCount = document.pageCount
            onPDFViewReady(view)
        }
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document !== document {
            uiView.document = document
        }
        DispatchQueue.main.async {
            if pageCount != document.pageCount {
                pageCount = document.pageCount
            }
        }
    }

    final class Coordinator: NSObject {
        @Binding var currentPageIndex: Int
        @Binding var pageCount: Int
        private var token: NSObjectProtocol?

        init(currentPageIndex: Binding<Int>, pageCount: Binding<Int>) {
            _currentPageIndex = currentPageIndex
            _pageCount = pageCount
        }

        func observe(_ pdfView: PDFView) {
            token = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: pdfView,
                queue: .main
            ) { [weak self, weak pdfView] _ in
                guard let self, let pdfView, let page = pdfView.currentPage, let doc = pdfView.document else {
                    return
                }
                self.currentPageIndex = max(0, doc.index(for: page))
                self.pageCount = doc.pageCount
            }
        }

        deinit {
            if let token {
                NotificationCenter.default.removeObserver(token)
            }
        }
    }
}

private struct PDFInkDrawingOverlay: View {
    let lineWidth: CGFloat
    let strokeColor: UIColor
    let onStrokeFinished: ([CGPoint]) -> Void

    @State private var activePoints: [CGPoint] = []

    var body: some View {
        Canvas { ctx, _ in
            guard activePoints.count >= 2 else { return }
            var path = Path()
            path.move(to: activePoints[0])
            for pt in activePoints.dropFirst() {
                path.addLine(to: pt)
            }
            ctx.stroke(
                path,
                with: .color(Color(uiColor: strokeColor)),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    activePoints.append(value.location)
                }
                .onEnded { _ in
                    let finished = activePoints
                    activePoints = []
                    onStrokeFinished(finished)
                }
        )
    }
}
