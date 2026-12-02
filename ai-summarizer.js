const MAX_TEXT_CHARS = 180000;
const scriptPromises = new Map();
let pdfModulePromise = null;

function loadScript(src, globalName) {
  if (window[globalName]) return Promise.resolve(window[globalName]);
  if (scriptPromises.has(src)) return scriptPromises.get(src);
  const promise = new Promise(function (resolve, reject) {
    const script = document.createElement("script");
    script.src = src;
    script.async = true;
    script.onload = function () {
      if (window[globalName]) resolve(window[globalName]);
      else reject(new Error("Could not load the document reader library."));
    };
    script.onerror = function () { reject(new Error("Could not load a document reader library. Check your internet connection.")); };
    document.head.append(script);
  });
  scriptPromises.set(src, promise);
  return promise;
}

async function extractPdfText(buffer) {
  if (!pdfModulePromise) pdfModulePromise = import("https://cdnjs.cloudflare.com/ajax/libs/pdf.js/4.10.38/pdf.min.mjs");
  const pdfjs = await pdfModulePromise;
  pdfjs.GlobalWorkerOptions.workerSrc = "https://cdnjs.cloudflare.com/ajax/libs/pdf.js/4.10.38/pdf.worker.min.mjs";
  const pdf = await pdfjs.getDocument({ data: new Uint8Array(buffer) }).promise;
  const pages = [];
  let length = 0;
  for (let pageNumber = 1; pageNumber <= pdf.numPages; pageNumber += 1) {
    const page = await pdf.getPage(pageNumber);
    const content = await page.getTextContent();
    const pageText = content.items.map(function (item) { return item.str || ""; }).join(" ");
    const block = "\n[Page " + pageNumber + "]\n" + pageText;
    pages.push(block);
    length += block.length;
    if (length >= MAX_TEXT_CHARS) break;
  }
  return pages.join("\n").slice(0, MAX_TEXT_CHARS);
}

async function extractDocxText(buffer) {
  const mammoth = await loadScript("https://cdn.jsdelivr.net/npm/mammoth@1.9.0/mammoth.browser.min.js", "mammoth");
  const result = await mammoth.extractRawText({ arrayBuffer: buffer });
  return (result.value || "").slice(0, MAX_TEXT_CHARS);
}

async function extractPptxText(buffer) {
  const JSZip = await loadScript("https://cdn.jsdelivr.net/npm/jszip@3.10.1/dist/jszip.min.js", "JSZip");
  const zip = await JSZip.loadAsync(buffer);
  const slideNames = Object.keys(zip.files).filter(function (name) {
    return /^ppt\/slides\/slide\d+\.xml$/.test(name);
  }).sort(function (left, right) {
    const leftNumber = Number(left.match(/slide(\d+)\.xml$/)[1]);
    const rightNumber = Number(right.match(/slide(\d+)\.xml$/)[1]);
    return leftNumber - rightNumber;
  });

  const slides = [];
  let length = 0;
  for (let index = 0; index < slideNames.length; index += 1) {
    const xmlText = await zip.file(slideNames[index]).async("text");
    const xml = new DOMParser().parseFromString(xmlText, "application/xml");
    if (xml.querySelector("parsererror")) throw new Error("This PowerPoint file could not be read.");
    const textNodes = Array.from(xml.getElementsByTagName("a:t"));
    const slideText = textNodes.map(function (node) { return node.textContent || ""; }).join(" ");
    const block = "\n[Slide " + (index + 1) + "]\n" + slideText;
    slides.push(block);
    length += block.length;
    if (length >= MAX_TEXT_CHARS) break;
  }
  return slides.join("\n").slice(0, MAX_TEXT_CHARS);
}

async function extractDocumentText(blob, filename) {
  const extension = (filename.split(".").pop() || "").toLowerCase();
  if (["txt", "md", "csv", "json", "log"].includes(extension)) return (await blob.text()).slice(0, MAX_TEXT_CHARS);
  const buffer = await blob.arrayBuffer();
  if (extension === "pdf") return extractPdfText(buffer);
  if (extension === "docx") return extractDocxText(buffer);
  if (extension === "pptx") return extractPptxText(buffer);
  if (["doc", "ppt"].includes(extension)) {
    throw new Error("Legacy .doc and .ppt files are not supported yet. Please save this file as .docx or .pptx and upload it again.");
  }
  throw new Error("AI Summary currently supports PDF, DOCX, PPTX and text files.");
}


function appendInlineMarkdown(parent, text) {
  const pattern = /(\*\*([^*]+)\*\*|__([^_]+)__|\*([^*]+)\*|_([^_]+)_|`([^`]+)`)/g;
  let lastIndex = 0;
  let match;
  while ((match = pattern.exec(text)) !== null) {
    if (match.index > lastIndex) parent.appendChild(document.createTextNode(text.slice(lastIndex, match.index)));
    let node;
    if (match[2] || match[3]) {
      node = document.createElement("strong");
      node.textContent = match[2] || match[3];
    } else if (match[4] || match[5]) {
      node = document.createElement("em");
      node.textContent = match[4] || match[5];
    } else {
      node = document.createElement("code");
      node.textContent = match[6];
    }
    parent.appendChild(node);
    lastIndex = pattern.lastIndex;
  }
  if (lastIndex < text.length) parent.appendChild(document.createTextNode(text.slice(lastIndex)));
}

function renderSummaryMarkdown(container, markdown) {
  container.replaceChildren();
  const lines = String(markdown || "").replace(/\r\n?/g, "\n").split("\n");
  let paragraph = [];
  let list = null;
  let listType = null;

  function flushParagraph() {
    if (!paragraph.length) return;
    const p = document.createElement("p");
    appendInlineMarkdown(p, paragraph.join(" "));
    container.appendChild(p);
    paragraph = [];
  }
  function flushList() {
    if (!list) return;
    container.appendChild(list);
    list = null;
    listType = null;
  }

  lines.forEach(function (rawLine) {
    const line = rawLine.trim();
    if (!line) {
      flushParagraph();
      flushList();
      return;
    }
    const heading = line.match(/^(#{1,4})\s+(.+)$/);
    if (heading) {
      flushParagraph(); flushList();
      const h = document.createElement("h" + Math.min(heading[1].length + 1, 5));
      appendInlineMarkdown(h, heading[2]);
      container.appendChild(h);
      return;
    }
    if (/^([-*_])\1\1+$/.test(line)) {
      flushParagraph(); flushList();
      const hr = document.createElement("hr");
      container.appendChild(hr);
      return;
    }
    const bullet = line.match(/^[-*+]\s+(.+)$/);
    const numbered = line.match(/^\d+[.)]\s+(.+)$/);
    const quote = line.match(/^>\s?(.+)$/);
    if (bullet || numbered) {
      flushParagraph();
      const type = bullet ? "ul" : "ol";
      if (!list || listType !== type) {
        flushList();
        list = document.createElement(type);
        listType = type;
      }
      const item = document.createElement("li");
      appendInlineMarkdown(item, (bullet || numbered)[1]);
      list.appendChild(item);
      return;
    }
    if (quote) {
      flushParagraph(); flushList();
      const blockquote = document.createElement("blockquote");
      appendInlineMarkdown(blockquote, quote[1]);
      container.appendChild(blockquote);
      return;
    }
    flushList();
    paragraph.push(line);
  });
  flushParagraph();
  flushList();
}

function createDialog() {
  const dialog = document.createElement("dialog");
  dialog.className = "ai-summary-dialog";
  dialog.innerHTML =
    '<div class="ai-summary-panel">' +
      '<header class="ai-summary-header"><div><p class="eyebrow">STUDYDROP AI</p><h2>AI Document Summary</h2><p id="aiSummaryFilename"></p></div>' +
      '<button type="button" class="ai-summary-close" id="aiSummaryClose" aria-label="Close">×</button></header>' +
      '<div class="ai-summary-options"><label for="aiSummaryStyle">Summary length</label><select id="aiSummaryStyle"><option value="short">Short</option><option value="medium" selected>Medium</option><option value="detailed">Detailed</option></select>' +
      '<label for="aiSummaryLanguage">Summary language</label><select id="aiSummaryLanguage"><option value="en" selected>English</option><option value="hi">Hindi (हिन्दी)</option></select>' +
      '<p class="ai-summary-privacy">When you click Generate Summary, extracted text from this document is sent to Google Gemini AI. The original file stays in your private StudyDrop Storage. Summaries are not saved to your account automatically.</p>' +
      '<button type="button" class="ai-summary-generate" id="aiSummaryGenerate">✨ Generate Summary</button></div>' +
      '<p class="ai-summary-status" id="aiSummaryStatus" role="status"></p>' +
      '<div class="ai-summary-result" id="aiSummaryResult" hidden aria-live="polite"></div>' +
      '<div class="ai-summary-result-actions" id="aiSummaryActions" hidden><button type="button" id="aiSummaryCopy">Copy Summary</button><button type="button" id="aiSummaryDownload">Download .txt</button></div>' +
    '</div>';
  document.body.append(dialog);
  return dialog;
}

export function createAiSummarizer(options) {
  const supabase = options.supabase;
  const showStatus = options.showStatus;
  const dialog = createDialog();
  const filenameLabel = dialog.querySelector("#aiSummaryFilename");
  const styleSelect = dialog.querySelector("#aiSummaryStyle");
  const languageSelect = dialog.querySelector("#aiSummaryLanguage");
  const generateButton = dialog.querySelector("#aiSummaryGenerate");
  const status = dialog.querySelector("#aiSummaryStatus");
  const result = dialog.querySelector("#aiSummaryResult");
  const actions = dialog.querySelector("#aiSummaryActions");
  const copyButton = dialog.querySelector("#aiSummaryCopy");
  const downloadButton = dialog.querySelector("#aiSummaryDownload");
  let activeUpload = null;
  let currentSummary = "";

  dialog.querySelector("#aiSummaryClose").onclick = function () { dialog.close(); };
  copyButton.onclick = async function () {
    if (!currentSummary) return;
    try {
      await navigator.clipboard.writeText(currentSummary);
      status.textContent = "Summary copied to clipboard.";
    } catch (_) {
      status.textContent = "Clipboard access is unavailable in this browser.";
    }
  };
  downloadButton.onclick = function () {
    if (!currentSummary || !activeUpload) return;
    const baseName = activeUpload.name.replace(/\.[^.]+$/, "");
    const blob = new Blob([currentSummary], { type: "text/plain;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = baseName + "-summary.txt";
    link.click();
    setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
  };

  generateButton.onclick = async function () {
    if (!activeUpload || generateButton.disabled) return;
    const upload = activeUpload;
    generateButton.disabled = true;
    result.hidden = true;
    actions.hidden = true;
    currentSummary = "";
    status.classList.remove("is-error");
    status.textContent = "Downloading your private document…";

    try {
      const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
      if (sessionError) throw sessionError;
      const session = sessionData && sessionData.session;
      if (!session || !session.access_token) throw new Error("Your session expired. Please sign in again.");

      const { data: signedData, error: signedError } = await supabase.storage
        .from("documents")
        .createSignedUrl(upload.storage_path, 300);
      if (signedError) throw signedError;

      const fileResponse = await fetch(signedData.signedUrl);
      if (!fileResponse.ok) throw new Error("Could not read this document from private Storage.");
      const blob = await fileResponse.blob();

      status.textContent = "Extracting document text…";
      const extractedText = await extractDocumentText(blob, upload.name);
      if (!extractedText || extractedText.trim().length < 80) {
        throw new Error("No readable text was found. Scanned/image-only PDFs need OCR and are not supported yet.");
      }

      status.textContent = "Sending extracted text securely to Gemini AI…";
      const response = await fetch("/api/summarize", {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: "Bearer " + session.access_token },
        body: JSON.stringify({ filename: upload.name, text: extractedText, style: styleSelect.value, language: languageSelect.value })
      });
      const payload = await response.json().catch(function () { return {}; });
      if (!response.ok) throw new Error(payload.error || "AI summarization failed.");
      if (!payload.summary) throw new Error("Gemini did not return a summary.");

      currentSummary = payload.summary;
      renderSummaryMarkdown(result, currentSummary);
      result.hidden = false;
      actions.hidden = false;
      status.textContent = "Summary ready. " + Number(payload.charactersProcessed || extractedText.length).toLocaleString() +
        " characters processed." + (extractedText.length >= MAX_TEXT_CHARS ? " The document reached the 180,000-character processing limit." : "");
      if (showStatus) showStatus("AI summary generated for " + upload.name + ".");
    } catch (error) {
      status.textContent = error.message || "Could not summarize this document.";
      status.classList.add("is-error");
    } finally {
      generateButton.disabled = false;
    }
  };

  return {
    open: function (upload) {
      activeUpload = upload;
      currentSummary = "";
      filenameLabel.textContent = upload.name;
      styleSelect.value = "medium";
      languageSelect.value = "en";
      status.classList.remove("is-error");
      status.textContent = "Choose a summary length, then generate your summary.";
      result.textContent = "";
      result.hidden = true;
      actions.hidden = true;
      generateButton.disabled = false;
      if (!dialog.open) dialog.showModal();
    }
  };
}
