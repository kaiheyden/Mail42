//! Office-Anhänge in Mail42 lesen (Kai 15.12.2026: „Reader so wie PDF … für doc, docx, Word oder Excel“).
//!
//! Word, Excel, PowerPoint, OpenDocument, CSV, RTF und Text werden hier in schlichtes, sicheres HTML
//! umgewandelt. Jede Oberfläche zeigt das in ihrer Webansicht, ohne Skripte und ohne Nachladen:
//! Bilder stecken als data:-Adressen im HTML. Nichts verlässt das Gerät.
//! Das genaue Seitenlayout (Ränder, Kopfzeilen) fällt bewusst weg; es liest sich wie eine saubere Mail.

use std::collections::HashMap;
use std::io::{Cursor, Read};

use base64::Engine as _;
use html_escape::encode_text as esc;
use quick_xml::events::Event;
use quick_xml::Reader;

/// Grenzen, damit riesige Tabellen das Gerät nicht lahmlegen.
const MAX_ROWS: usize = 2000;
const MAX_COLS: usize = 60;
const MAX_IMAGE: usize = 6 * 1024 * 1024;

/// Welche Art von Dokument der Name verspricht. Leer = kein Office-Dokument, das Mail42 zeigen kann.
pub fn kind(name: &str, mime: &str) -> &'static str {
    let n = name.to_lowercase();
    let ext = n.rsplit_once('.').map(|(_, e)| e).unwrap_or("");
    let m = mime.to_lowercase();
    match ext {
        "docx" | "docm" | "dotx" => "docx",
        "doc" | "dot" => "doc",
        "odt" | "ott" => "odt",
        "rtf" => "rtf",
        "xlsx" | "xlsm" | "xls" | "xlsb" | "ods" => "sheet",
        "csv" => "csv",
        "tsv" => "csv",
        "pptx" | "ppsx" | "pptm" => "pptx",
        "odp" => "odp",
        "txt" | "log" | "md" => "txt",
        _ if m.contains("wordprocessingml") => "docx",
        _ if m.contains("spreadsheetml") || m.contains("ms-excel") || m.contains("opendocument.spreadsheet") => "sheet",
        _ if m.contains("presentationml") => "pptx",
        _ if m.contains("msword") => "doc",
        _ if m.contains("opendocument.text") => "odt",
        _ if m == "text/csv" => "csv",
        _ if m == "application/rtf" || m == "text/rtf" => "rtf",
        _ if m == "text/plain" => "txt",
        _ => "",
    }
}

/// Das Dokument als ganze HTML-Seite. `dark` wählt die Farben passend zur App.
pub fn to_html(name: &str, mime: &str, data: &[u8], dark: bool) -> Result<String, String> {
    let body = match kind(name, mime) {
        "docx" => docx(data)?,
        "odt" => odf_text(data, "content.xml")?,
        "odp" => odf_text(data, "content.xml")?,
        "rtf" => paragraphs(&rtf_text(&String::from_utf8_lossy(data))),
        "doc" => {
            let t = doc_text(data);
            if t.trim().is_empty() {
                return Err("Aus dieser alten Word-Datei lässt sich kein Text lesen. Bitte mit „Öffnen mit …“ ansehen.".into());
            }
            format!("<p class=\"note\">Alte Word-Datei: nur der Text, ohne Formatierung.</p>{}", paragraphs(&t))
        }
        "sheet" => sheet(data)?,
        "csv" => csv(&decode_text(data), name.to_lowercase().ends_with(".tsv")),
        "pptx" => pptx(data)?,
        "txt" => format!("<pre>{}</pre>", esc(&decode_text(data))),
        _ => return Err("Diese Datei kann Mail42 nicht selbst anzeigen.".into()),
    };
    Ok(page(&body, dark))
}

fn page(body: &str, dark: bool) -> String {
    let (bg, fg, dim, line, head) = if dark {
        ("#111114", "#E8E8EA", "#9A9AA0", "#2A2A30", "#1C1C21")
    } else {
        ("#FFFFFF", "#1A1A1E", "#6A6A72", "#E3E3E8", "#F4F4F6")
    };
    format!(
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\">\
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\
<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'\">\
<style>\
html,body{{margin:0;background:{bg};color:{fg};font-family:-apple-system,'Segoe UI',Roboto,Inter,sans-serif;font-size:15px;line-height:1.5}}\
.doc{{padding:16px 18px 48px;max-width:900px;margin:0 auto;overflow-wrap:anywhere}}\
h1{{font-size:1.45em;margin:.9em 0 .4em}}h2{{font-size:1.25em;margin:.9em 0 .4em}}h3{{font-size:1.1em;margin:.8em 0 .3em}}\
p{{margin:0 0 .55em}}img{{max-width:100%;height:auto}}pre{{white-space:pre-wrap;font-family:ui-monospace,Menlo,monospace;font-size:13px}}\
table{{border-collapse:collapse;margin:.4em 0 1em;font-size:13.5px}}td,th{{border:1px solid {line};padding:4px 8px;vertical-align:top;text-align:left}}\
th{{background:{head};font-weight:600;color:{dim}}}.num{{text-align:right;white-space:nowrap}}\
.note{{color:{dim};font-size:13px}}.slide{{border:1px solid {line};border-radius:12px;padding:14px 16px;margin:0 0 14px}}\
.slide .nr{{color:{dim};font-size:12px;margin-bottom:6px}}\
.tabs{{position:sticky;top:0;background:{bg};padding:8px 12px;border-bottom:1px solid {line};white-space:nowrap;overflow-x:auto;z-index:2}}\
.tabs label{{display:inline-block;padding:5px 12px;margin-right:6px;border-radius:14px;color:{dim};font-size:13.5px}}\
.sheets input{{display:none}}.sheet{{display:none;padding:8px 12px 40px;overflow-x:auto}}\
.sheet table{{white-space:nowrap}}td.rn{{color:{dim};background:{head};text-align:right}}\
</style></head><body>{body}</body></html>"
    )
}

// ------------------------------------------------------------------ kleine XML-Hilfe

#[derive(Debug, Default)]
struct Node {
    name: String,
    attrs: Vec<(String, String)>,
    kids: Vec<Item>,
}

#[derive(Debug)]
enum Item {
    El(Node),
    Text(String),
}

impl Node {
    fn local(&self) -> &str {
        self.name.rsplit(':').next().unwrap_or(&self.name)
    }
    fn attr(&self, key: &str) -> Option<&str> {
        self.attrs.iter().find(|(k, _)| k == key || k.rsplit(':').next() == Some(key)).map(|(_, v)| v.as_str())
    }
    fn els(&self) -> impl Iterator<Item = &Node> {
        self.kids.iter().filter_map(|k| if let Item::El(n) = k { Some(n) } else { None })
    }
    fn child(&self, local: &str) -> Option<&Node> {
        self.els().find(|n| n.local() == local)
    }
    /// Erstes Element mit diesem Namen irgendwo darunter.
    fn find(&self, local: &str) -> Option<&Node> {
        for n in self.els() {
            if n.local() == local {
                return Some(n);
            }
            if let Some(f) = n.find(local) {
                return Some(f);
            }
        }
        None
    }
}

fn parse_xml(xml: &str) -> Node {
    let mut reader = Reader::from_str(xml);
    let mut stack: Vec<Node> = vec![Node { name: "#root".into(), ..Default::default() }];
    let start = |e: &quick_xml::events::BytesStart| Node {
        name: e.name().as_ref().to_string(),
        attrs: e
            .attributes()
            .flatten()
            .map(|a| (a.key.as_ref().to_string(), html_escape::decode_html_entities(&a.value).into_owned()))
            .collect(),
        kids: vec![],
    };
    let push_text = |stack: &mut Vec<Node>, t: &str| {
        if let Some(top) = stack.last_mut() {
            if let Some(Item::Text(last)) = top.kids.last_mut() {
                last.push_str(t);
            } else {
                top.kids.push(Item::Text(t.to_string()));
            }
        }
    };
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => stack.push(start(&e)),
            Ok(Event::Empty(e)) => {
                let n = start(&e);
                if let Some(top) = stack.last_mut() {
                    top.kids.push(Item::El(n));
                }
            }
            Ok(Event::End(_)) => {
                if stack.len() > 1 {
                    let n = stack.pop().unwrap();
                    stack.last_mut().unwrap().kids.push(Item::El(n));
                }
            }
            Ok(Event::Text(t)) => push_text(&mut stack, &t.xml10_content()),
            Ok(Event::CData(t)) => push_text(&mut stack, &t),
            Ok(Event::GeneralRef(r)) => {
                let s = match r.resolve_char_ref() {
                    Ok(Some(c)) => c.to_string(),
                    _ => match &*r {
                        "amp" => "&".into(),
                        "lt" => "<".into(),
                        "gt" => ">".into(),
                        "quot" => "\"".into(),
                        "apos" => "'".into(),
                        _ => String::new(),
                    },
                };
                push_text(&mut stack, &s);
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    while stack.len() > 1 {
        let n = stack.pop().unwrap();
        stack.last_mut().unwrap().kids.push(Item::El(n));
    }
    stack.pop().unwrap()
}

fn open_zip(data: &[u8]) -> Result<zip::ZipArchive<Cursor<&[u8]>>, String> {
    zip::ZipArchive::new(Cursor::new(data)).map_err(|_| "Die Datei ist beschädigt oder kein Office-Dokument.".to_string())
}

fn zip_text(z: &mut zip::ZipArchive<Cursor<&[u8]>>, path: &str) -> Option<String> {
    let mut f = z.by_name(path).ok()?;
    let mut s = String::new();
    f.read_to_string(&mut s).ok()?;
    Some(s)
}

fn zip_bytes(z: &mut zip::ZipArchive<Cursor<&[u8]>>, path: &str) -> Option<Vec<u8>> {
    let mut f = z.by_name(path).ok()?;
    if f.size() as usize > MAX_IMAGE {
        return None;
    }
    let mut v = vec![];
    f.read_to_end(&mut v).ok()?;
    Some(v)
}

/// Bild aus dem Archiv als data:-Adresse (nur gängige Bildformate).
fn image_uri(z: &mut zip::ZipArchive<Cursor<&[u8]>>, path: &str) -> Option<String> {
    let lower = path.to_lowercase();
    let mime = if lower.ends_with(".png") {
        "image/png"
    } else if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        "image/jpeg"
    } else if lower.ends_with(".gif") {
        "image/gif"
    } else if lower.ends_with(".bmp") {
        "image/bmp"
    } else {
        return None;
    };
    let bytes = zip_bytes(z, path)?;
    Some(format!("data:{mime};base64,{}", base64::engine::general_purpose::STANDARD.encode(bytes)))
}

/// Beziehungen (rId → Ziel) einer Teil-Datei, Ziele als Pfad im Archiv.
fn rels(z: &mut zip::ZipArchive<Cursor<&[u8]>>, rels_path: &str, base_dir: &str) -> HashMap<String, String> {
    let mut out = HashMap::new();
    let Some(xml) = zip_text(z, rels_path) else { return out };
    let root = parse_xml(&xml);
    if let Some(r) = root.find("Relationships") {
        for n in r.els() {
            if let (Some(id), Some(t)) = (n.attr("Id"), n.attr("Target")) {
                out.insert(id.to_string(), resolve(base_dir, t));
            }
        }
    }
    out
}

fn resolve(base_dir: &str, target: &str) -> String {
    if let Some(abs) = target.strip_prefix('/') {
        return abs.to_string();
    }
    let mut parts: Vec<&str> = base_dir.split('/').filter(|s| !s.is_empty()).collect();
    for seg in target.split('/') {
        match seg {
            ".." => {
                parts.pop();
            }
            "." | "" => {}
            s => parts.push(s),
        }
    }
    parts.join("/")
}

// ------------------------------------------------------------------ Word (docx)

fn docx(data: &[u8]) -> Result<String, String> {
    let mut z = open_zip(data)?;
    let xml = zip_text(&mut z, "word/document.xml").ok_or("In der Datei steht kein Word-Text.")?;
    let rel = rels(&mut z, "word/_rels/document.xml.rels", "word");
    let root = parse_xml(&xml);
    let body = root.find("body").ok_or("In der Datei steht kein Word-Text.")?;
    let mut out = String::from("<div class=\"doc\">");
    let mut list_open = false;
    for n in body.els() {
        word_block(n, &mut z, &rel, &mut out, &mut list_open);
    }
    if list_open {
        out.push_str("</ul>");
    }
    out.push_str("</div>");
    Ok(out)
}

fn word_block(
    n: &Node,
    z: &mut zip::ZipArchive<Cursor<&[u8]>>,
    rel: &HashMap<String, String>,
    out: &mut String,
    list_open: &mut bool,
) {
    match n.local() {
        "p" => {
            let props = n.child("pPr");
            let style = props.and_then(|p| p.child("pStyle")).and_then(|s| s.attr("val")).unwrap_or("").to_lowercase();
            let is_list = props.and_then(|p| p.child("numPr")).is_some() || style.contains("list");
            let inner = word_runs(n, z, rel);
            if is_list {
                if !*list_open {
                    out.push_str("<ul>");
                    *list_open = true;
                }
                out.push_str(&format!("<li>{inner}</li>"));
                return;
            }
            if *list_open {
                out.push_str("</ul>");
                *list_open = false;
            }
            let tag = if style == "title" || style.ends_with("heading1") || style == "berschrift1" || style.contains("heading1") || style.contains("berschrift1") {
                "h1"
            } else if style.contains("heading2") || style.contains("berschrift2") || style == "subtitle" {
                "h2"
            } else if style.contains("heading") || style.contains("berschrift") {
                "h3"
            } else {
                "p"
            };
            if inner.trim().is_empty() {
                out.push_str("<p>&nbsp;</p>");
            } else {
                out.push_str(&format!("<{tag}>{inner}</{tag}>"));
            }
        }
        "tbl" => {
            if *list_open {
                out.push_str("</ul>");
                *list_open = false;
            }
            out.push_str("<table>");
            for tr in n.els().filter(|e| e.local() == "tr") {
                out.push_str("<tr>");
                for tc in tr.els().filter(|e| e.local() == "tc") {
                    let span = tc.child("tcPr").and_then(|p| p.child("gridSpan")).and_then(|g| g.attr("val")).and_then(|v| v.parse::<u32>().ok()).unwrap_or(1);
                    out.push_str(&if span > 1 { format!("<td colspan=\"{span}\">") } else { "<td>".into() });
                    let mut inner_list = false;
                    for c in tc.els() {
                        word_block(c, z, rel, out, &mut inner_list);
                    }
                    if inner_list {
                        out.push_str("</ul>");
                    }
                    out.push_str("</td>");
                }
                out.push_str("</tr>");
            }
            out.push_str("</table>");
        }
        "sdt" => {
            if let Some(c) = n.child("sdtContent") {
                for k in c.els() {
                    word_block(k, z, rel, out, list_open);
                }
            }
        }
        _ => {}
    }
}

fn word_runs(n: &Node, z: &mut zip::ZipArchive<Cursor<&[u8]>>, rel: &HashMap<String, String>) -> String {
    let mut out = String::new();
    for k in n.els() {
        match k.local() {
            "r" => {
                let pr = k.child("rPr");
                let on = |tag: &str| pr.and_then(|p| p.child(tag)).is_some_and(|b| !matches!(b.attr("val"), Some("0") | Some("false")));
                let (b, i, u) = (on("b"), on("i"), pr.and_then(|p| p.child("u")).is_some_and(|x| x.attr("val") != Some("none")));
                let mut text = String::new();
                for c in k.els() {
                    match c.local() {
                        "t" => text.push_str(&esc(&node_text(c))),
                        "tab" => text.push_str("&emsp;"),
                        "br" | "cr" => text.push_str("<br>"),
                        "drawing" | "pict" | "object" => {
                            if let Some(id) = c.find("blip").and_then(|b| b.attr("embed")).or_else(|| c.find("imagedata").and_then(|b| b.attr("id"))) {
                                if let Some(src) = rel.get(id).and_then(|p| image_uri(z, p)) {
                                    text.push_str(&format!("<img src=\"{src}\">"));
                                }
                            }
                        }
                        _ => {}
                    }
                }
                if text.is_empty() {
                    continue;
                }
                if b {
                    text = format!("<b>{text}</b>");
                }
                if i {
                    text = format!("<i>{text}</i>");
                }
                if u {
                    text = format!("<u>{text}</u>");
                }
                out.push_str(&text);
            }
            "hyperlink" | "ins" | "smartTag" | "fldSimple" => out.push_str(&word_runs(k, z, rel)),
            _ => {}
        }
    }
    out
}

fn node_text(n: &Node) -> String {
    let mut s = String::new();
    for k in &n.kids {
        match k {
            Item::Text(t) => s.push_str(t),
            Item::El(e) => s.push_str(&node_text(e)),
        }
    }
    s
}

// ------------------------------------------------------------------ OpenDocument (odt, odp)

fn odf_text(data: &[u8], part: &str) -> Result<String, String> {
    let mut z = open_zip(data)?;
    let xml = zip_text(&mut z, part).ok_or("In der Datei steht kein Text.")?;
    let root = parse_xml(&xml);
    let body = root.find("body").ok_or("In der Datei steht kein Text.")?;
    let mut out = String::from("<div class=\"doc\">");
    odf_block(body, &mut z, &mut out);
    out.push_str("</div>");
    Ok(out)
}

fn odf_block(n: &Node, z: &mut zip::ZipArchive<Cursor<&[u8]>>, out: &mut String) {
    for k in n.els() {
        match k.local() {
            "h" => out.push_str(&format!("<h2>{}</h2>", odf_inline(k, z))),
            "p" => {
                let t = odf_inline(k, z);
                out.push_str(&if t.trim().is_empty() { "<p>&nbsp;</p>".into() } else { format!("<p>{t}</p>") });
            }
            "list" => {
                out.push_str("<ul>");
                for item in k.els().filter(|e| e.local() == "list-item") {
                    out.push_str("<li>");
                    odf_block(item, z, out);
                    out.push_str("</li>");
                }
                out.push_str("</ul>");
            }
            "table" => {
                out.push_str("<table>");
                for row in k.els().filter(|e| e.local() == "table-row" || e.local() == "table-header-rows") {
                    let rows: Vec<&Node> = if row.local() == "table-header-rows" { row.els().filter(|e| e.local() == "table-row").collect() } else { vec![row] };
                    for r in rows {
                        out.push_str("<tr>");
                        for c in r.els().filter(|e| e.local() == "table-cell") {
                            out.push_str("<td>");
                            odf_block(c, z, out);
                            out.push_str("</td>");
                        }
                        out.push_str("</tr>");
                    }
                }
                out.push_str("</table>");
            }
            "page" => {
                out.push_str("<div class=\"slide\">");
                odf_block(k, z, out);
                out.push_str("</div>");
            }
            "frame" | "text-box" | "section" | "text" | "presentation" | "drawing" | "custom-shape" => odf_block(k, z, out),
            "image" => {
                if let Some(src) = k.attr("href").and_then(|h| image_uri(z, h)) {
                    out.push_str(&format!("<p><img src=\"{src}\"></p>"));
                }
            }
            _ => {}
        }
    }
}

fn odf_inline(n: &Node, z: &mut zip::ZipArchive<Cursor<&[u8]>>) -> String {
    let mut s = String::new();
    for k in &n.kids {
        match k {
            Item::Text(t) => s.push_str(&esc(t)),
            Item::El(e) => match e.local() {
                "s" => s.push(' '),
                "tab" => s.push_str("&emsp;"),
                "line-break" => s.push_str("<br>"),
                "frame" => {
                    if let Some(src) = e.find("image").and_then(|i| i.attr("href")).and_then(|h| image_uri(z, h)) {
                        s.push_str(&format!("<img src=\"{src}\">"));
                    }
                }
                "note" | "annotation" => {}
                _ => s.push_str(&odf_inline(e, z)),
            },
        }
    }
    s
}

// ------------------------------------------------------------------ PowerPoint (pptx)

fn pptx(data: &[u8]) -> Result<String, String> {
    let mut z = open_zip(data)?;
    let mut slides: Vec<(u32, String)> = z
        .file_names()
        .filter_map(|f| {
            let f = f.ok()?.to_string();
            let n: u32 = f.strip_prefix("ppt/slides/slide")?.strip_suffix(".xml")?.parse().ok()?;
            Some((n, f))
        })
        .collect();
    slides.sort();
    if slides.is_empty() {
        return Err("In der Datei stehen keine Folien.".into());
    }
    let mut out = String::from("<div class=\"doc\">");
    for (i, (nr, path)) in slides.iter().enumerate() {
        let Some(xml) = zip_text(&mut z, path) else { continue };
        let rel = rels(&mut z, &format!("ppt/slides/_rels/slide{nr}.xml.rels"), "ppt/slides");
        let root = parse_xml(&xml);
        out.push_str(&format!("<div class=\"slide\"><div class=\"nr\">Folie {}</div>", i + 1));
        if let Some(tree) = root.find("spTree") {
            ppt_shapes(tree, &mut z, &rel, &mut out);
        }
        out.push_str("</div>");
    }
    out.push_str("</div>");
    Ok(out)
}

fn ppt_shapes(n: &Node, z: &mut zip::ZipArchive<Cursor<&[u8]>>, rel: &HashMap<String, String>, out: &mut String) {
    for k in n.els() {
        match k.local() {
            "sp" => {
                let title = k.find("ph").and_then(|p| p.attr("type")).is_some_and(|t| t == "title" || t == "ctrTitle");
                if let Some(body) = k.child("txBody") {
                    for p in body.els().filter(|e| e.local() == "p") {
                        let mut line = String::new();
                        for r in p.els() {
                            match r.local() {
                                "r" | "fld" => {
                                    let t = r.child("t").map(node_text).unwrap_or_default();
                                    let b = r.child("rPr").and_then(|x| x.attr("b")) == Some("1");
                                    line.push_str(&if b { format!("<b>{}</b>", esc(&t)) } else { esc(&t).into_owned() });
                                }
                                "br" => line.push_str("<br>"),
                                _ => {}
                            }
                        }
                        if line.trim().is_empty() {
                            continue;
                        }
                        let bullet = p.child("pPr").and_then(|x| x.attr("lvl")).is_some();
                        out.push_str(&if title {
                            format!("<h2>{line}</h2>")
                        } else if bullet {
                            format!("<p>• {line}</p>")
                        } else {
                            format!("<p>{line}</p>")
                        });
                    }
                }
            }
            "pic" => {
                if let Some(src) = k.find("blip").and_then(|b| b.attr("embed")).and_then(|id| rel.get(id)).and_then(|p| image_uri(z, p)) {
                    out.push_str(&format!("<p><img src=\"{src}\"></p>"));
                }
            }
            "graphicFrame" => {
                if let Some(tbl) = k.find("tbl") {
                    out.push_str("<table>");
                    for tr in tbl.els().filter(|e| e.local() == "tr") {
                        out.push_str("<tr>");
                        for tc in tr.els().filter(|e| e.local() == "tc") {
                            out.push_str(&format!("<td>{}</td>", esc(&node_text(tc))));
                        }
                        out.push_str("</tr>");
                    }
                    out.push_str("</table>");
                }
            }
            "grpSp" => ppt_shapes(k, z, rel, out),
            _ => {}
        }
    }
}

// ------------------------------------------------------------------ Tabellen (xlsx, xls, ods, csv)

fn sheet(data: &[u8]) -> Result<String, String> {
    use calamine::{Data, Reader as _};
    let mut wb = calamine::open_workbook_auto_from_rs(Cursor::new(data.to_vec()))
        .map_err(|_| "Die Tabelle lässt sich nicht lesen (beschädigt oder mit Kennwort geschützt).".to_string())?;
    let names = wb.sheet_names().to_vec();
    let mut sheets: Vec<(String, String)> = vec![];
    for name in names {
        let Ok(range) = wb.worksheet_range(&name) else { continue };
        let mut html = String::from("<table>");
        let (h, w) = range.get_size();
        let w = w.min(MAX_COLS);
        // Spaltenköpfe A, B, C … wie in Excel.
        html.push_str("<tr><th></th>");
        let start_col = range.start().map(|s| s.1 as usize).unwrap_or(0);
        let start_row = range.start().map(|s| s.0 as usize).unwrap_or(0);
        for c in 0..w {
            html.push_str(&format!("<th>{}</th>", col_name(start_col + c)));
        }
        html.push_str("</tr>");
        for (r, row) in range.rows().take(MAX_ROWS).enumerate() {
            html.push_str(&format!("<tr><td class=\"rn\">{}</td>", start_row + r + 1));
            for cell in row.iter().take(w) {
                let (text, num) = match cell {
                    Data::Empty => (String::new(), false),
                    Data::String(s) => (s.clone(), false),
                    Data::Int(i) => (i.to_string(), true),
                    Data::Float(f) => (number(*f), true),
                    Data::Bool(b) => ((if *b { "WAHR" } else { "FALSCH" }).to_string(), false),
                    Data::DateTime(d) => (excel_date(d.as_f64(), d.is_duration()), true),
                    Data::DateTimeIso(s) | Data::DurationIso(s) => (s.clone(), true),
                    Data::Error(e) => (format!("#{e:?}"), false),
                };
                html.push_str(&if num { format!("<td class=\"num\">{}</td>", esc(&text)) } else { format!("<td>{}</td>", esc(&text)) });
            }
            html.push_str("</tr>");
        }
        html.push_str("</table>");
        if h > MAX_ROWS {
            html.push_str(&format!("<p class=\"note\">Gezeigt werden die ersten {MAX_ROWS} von {h} Zeilen.</p>"));
        }
        if h == 0 {
            html = "<p class=\"note\">Dieses Blatt ist leer.</p>".into();
        }
        sheets.push((name, html));
    }
    if sheets.is_empty() {
        return Err("In der Tabelle stehen keine Blätter.".into());
    }
    Ok(tabbed(&sheets))
}

/// Mehrere Blätter mit Reitern oben, ganz ohne Skript (Auswahlknöpfe und CSS).
fn tabbed(sheets: &[(String, String)]) -> String {
    let mut css = String::from("<style>");
    let mut tabs = String::from("<div class=\"tabs\">");
    let mut body = String::new();
    for (i, (name, _)) in sheets.iter().enumerate() {
        css.push_str(&format!("#t{i}:checked~#v{i}{{display:block}}"));
        css.push_str(&format!("body:has(#t{i}:checked) label[for=t{i}]{{background:#58B4FF;color:#fff}}"));
        tabs.push_str(&format!("<label for=\"t{i}\">{}</label>", esc(name)));
        body.push_str(&format!("<input type=\"radio\" name=\"blatt\" id=\"t{i}\"{}>", if i == 0 { " checked" } else { "" }));
    }
    for (i, (_, html)) in sheets.iter().enumerate() {
        body.push_str(&format!("<div class=\"sheet\" id=\"v{i}\">{html}</div>"));
    }
    css.push_str("</style>");
    tabs.push_str("</div>");
    if sheets.len() == 1 {
        return format!("{css}<div class=\"sheets\">{body}</div>");
    }
    format!("{css}{tabs}<div class=\"sheets\">{body}</div>")
}

fn col_name(mut c: usize) -> String {
    let mut s = String::new();
    loop {
        s.insert(0, (b'A' + (c % 26) as u8) as char);
        if c < 26 {
            break;
        }
        c = c / 26 - 1;
    }
    s
}

/// Zahl auf deutsche Art: Komma, höchstens 10 Stellen hinter dem Komma, ohne Nullen am Ende.
fn number(f: f64) -> String {
    if f.fract() == 0.0 && f.abs() < 1e15 {
        return format!("{}", f as i64);
    }
    let s = format!("{f:.10}");
    let s = s.trim_end_matches('0').trim_end_matches('.');
    s.replace('.', ",")
}

/// Excel-Datum (Tage seit 30.12.1899) als „TT.MM.JJJJ“ bzw. mit Uhrzeit.
fn excel_date(v: f64, duration: bool) -> String {
    if duration {
        let secs = (v * 86400.0).round() as i64;
        return format!("{}:{:02}:{:02}", secs / 3600, (secs / 60) % 60, secs % 60);
    }
    let days = v.floor() as i64;
    let secs = ((v - v.floor()) * 86400.0).round() as i64;
    let base = chrono::NaiveDate::from_ymd_opt(1899, 12, 30).unwrap();
    let Some(date) = base.checked_add_signed(chrono::Duration::days(days)) else { return number(v) };
    if v < 1.0 {
        return format!("{:02}:{:02}", secs / 3600, (secs / 60) % 60);
    }
    if secs == 0 {
        date.format("%d.%m.%Y").to_string()
    } else {
        format!("{} {:02}:{:02}", date.format("%d.%m.%Y"), secs / 3600, (secs / 60) % 60)
    }
}

fn csv(text: &str, tabs: bool) -> String {
    let first = text.lines().next().unwrap_or("");
    let sep = if tabs || first.matches('\t').count() > 0 {
        '\t'
    } else if first.matches(';').count() >= first.matches(',').count() && first.contains(';') {
        ';'
    } else {
        ','
    };
    let mut rows: Vec<Vec<String>> = vec![];
    let mut row: Vec<String> = vec![];
    let mut cell = String::new();
    let mut quoted = false;
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if quoted {
            if c == '"' {
                if chars.peek() == Some(&'"') {
                    cell.push('"');
                    chars.next();
                } else {
                    quoted = false;
                }
            } else {
                cell.push(c);
            }
        } else if c == '"' && cell.is_empty() {
            quoted = true;
        } else if c == sep {
            row.push(std::mem::take(&mut cell));
        } else if c == '\n' {
            row.push(std::mem::take(&mut cell).trim_end_matches('\r').to_string());
            rows.push(std::mem::take(&mut row));
            if rows.len() >= MAX_ROWS {
                break;
            }
        } else {
            cell.push(c);
        }
    }
    if !cell.is_empty() || !row.is_empty() {
        row.push(cell);
        rows.push(row);
    }
    let mut html = String::from("<table>");
    for (i, r) in rows.iter().enumerate() {
        html.push_str("<tr>");
        for c in r.iter().take(MAX_COLS) {
            let num = !c.is_empty() && c.chars().all(|ch| ch.is_ascii_digit() || ",.-+ %€".contains(ch));
            let tag = if i == 0 { "th" } else { "td" };
            html.push_str(&format!("<{tag}{}>{}</{tag}>", if num && i > 0 { " class=\"num\"" } else { "" }, esc(c)));
        }
        html.push_str("</tr>");
    }
    html.push_str("</table>");
    tabbed(&[("Tabelle".into(), html)])
}

// ------------------------------------------------------------------ Text, RTF, altes Word

/// Text in UTF-8, sonst Windows-1252 (so schicken es ältere Programme).
fn decode_text(data: &[u8]) -> String {
    let data = data.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(data);
    if data.starts_with(&[0xFF, 0xFE]) {
        let u: Vec<u16> = data[2..].chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
        return String::from_utf16_lossy(&u);
    }
    match std::str::from_utf8(data) {
        Ok(s) => s.to_string(),
        Err(_) => data.iter().map(|&b| cp1252(b)).collect(),
    }
}

fn cp1252(b: u8) -> char {
    const HIGH: [char; 32] = [
        '€', '\u{81}', '‚', 'ƒ', '„', '…', '†', '‡', 'ˆ', '‰', 'Š', '‹', 'Œ', '\u{8D}', 'Ž', '\u{8F}', '\u{90}', '‘', '’', '“',
        '”', '•', '–', '—', '˜', '™', 'š', '›', 'œ', '\u{9D}', 'ž', 'Ÿ',
    ];
    if (0x80..0xA0).contains(&b) {
        HIGH[(b - 0x80) as usize]
    } else {
        b as char
    }
}

/// Absätze aus reinem Text.
fn paragraphs(text: &str) -> String {
    let mut out = String::from("<div class=\"doc\">");
    for para in text.split("\n\n") {
        let p = para.trim_matches('\n');
        if p.trim().is_empty() {
            continue;
        }
        out.push_str(&format!("<p>{}</p>", esc(p).replace('\n', "<br>")));
    }
    out.push_str("</div>");
    out
}

/// RTF grob in Text: Steuerwörter weg, Absätze und Sonderzeichen bleiben.
fn rtf_text(rtf: &str) -> String {
    let skip_groups = ["fonttbl", "colortbl", "stylesheet", "info", "pict", "header", "footer", "listtable", "listoverridetable", "themedata", "colorschememapping", "latentstyles", "datastore", "xmlnstbl", "rsidtbl", "generator"];
    let b = rtf.as_bytes();
    let mut out = String::new();
    let mut i = 0;
    // Tiefe, ab der eine Gruppe übersprungen wird (None = nichts überspringen).
    let mut depth = 0i32;
    let mut skip_at: Option<i32> = None;
    let mut uc_skip = 0usize;
    while i < b.len() {
        let c = b[i];
        match c {
            b'{' => {
                depth += 1;
                i += 1;
                if skip_at.is_none() && b.get(i) == Some(&b'\\') && b.get(i + 1) == Some(&b'*') {
                    skip_at = Some(depth);
                }
            }
            b'}' => {
                if skip_at == Some(depth) {
                    skip_at = None;
                }
                depth -= 1;
                i += 1;
            }
            b'\\' => {
                i += 1;
                let Some(&n) = b.get(i) else { break };
                if n == b'\'' {
                    let hex = rtf.get(i + 1..i + 3).unwrap_or("");
                    if skip_at.is_none() {
                        if uc_skip > 0 {
                            uc_skip -= 1;
                        } else if let Ok(v) = u8::from_str_radix(hex, 16) {
                            out.push(cp1252(v));
                        }
                    }
                    i += 3;
                    continue;
                }
                if !n.is_ascii_alphabetic() {
                    if skip_at.is_none() {
                        match n {
                            b'\\' | b'{' | b'}' => out.push(n as char),
                            b'~' => out.push(' '),
                            b'-' | b'_' => out.push('-'),
                            _ => {}
                        }
                    }
                    i += 1;
                    continue;
                }
                let start = i;
                while i < b.len() && b[i].is_ascii_alphabetic() {
                    i += 1;
                }
                let word = &rtf[start..i];
                let ns = i;
                if i < b.len() && (b[i] == b'-' || b[i].is_ascii_digit()) {
                    i += 1;
                    while i < b.len() && b[i].is_ascii_digit() {
                        i += 1;
                    }
                }
                let num: Option<i32> = rtf[ns..i].parse().ok();
                if i < b.len() && b[i] == b' ' {
                    i += 1;
                }
                if skip_at.is_none() && skip_groups.contains(&word) {
                    skip_at = Some(depth);
                    continue;
                }
                if skip_at.is_some() {
                    continue;
                }
                match word {
                    "par" | "line" | "sect" | "page" => out.push('\n'),
                    "row" => out.push('\n'),
                    "cell" | "tab" => out.push('\t'),
                    "u" => {
                        if let Some(v) = num {
                            let v = if v < 0 { v + 65536 } else { v };
                            if let Some(ch) = char::from_u32(v as u32) {
                                out.push(ch);
                            }
                            uc_skip = 1;
                        }
                    }
                    "emdash" => out.push('—'),
                    "endash" => out.push('–'),
                    "bullet" => out.push('•'),
                    "lquote" => out.push('‘'),
                    "rquote" => out.push('’'),
                    "ldblquote" => out.push('„'),
                    "rdblquote" => out.push('“'),
                    _ => {}
                }
            }
            b'\r' | b'\n' => i += 1,
            _ => {
                if skip_at.is_none() {
                    if uc_skip > 0 {
                        uc_skip -= 1;
                    } else {
                        // Mehrbyte-UTF-8 im RTF (selten) ganz übernehmen.
                        let len = utf8_len(c);
                        out.push_str(&String::from_utf8_lossy(&b[i..(i + len).min(b.len())]));
                        i += len;
                        continue;
                    }
                }
                i += 1;
            }
        }
    }
    // „\par“ steht pro Absatz; zwei Zeilenwechsel machen daraus Absätze in [paragraphs].
    out.replace('\n', "\n\n")
}

fn utf8_len(c: u8) -> usize {
    match c {
        0xF0..=0xF7 => 4,
        0xE0..=0xEF => 3,
        0xC0..=0xDF => 2,
        _ => 1,
    }
}

/// Alte Word-Datei (.doc, Word 97–2003): nur der lesbare Text, so gut es ohne den ganzen
/// Datei-Aufbau geht. Word speichert Text als 16-Bit-Zeichen oder als Windows-1252.
fn doc_text(data: &[u8]) -> String {
    let wide = runs_utf16(data);
    let narrow = runs_8bit(data);
    let letters = |s: &str| s.chars().filter(|c| c.is_alphabetic()).count();
    let best = if letters(&wide) >= letters(&narrow) { wide } else { narrow };
    best.replace('\r', "\n\n").replace('\u{7}', "\t")
}

fn readable(c: char) -> bool {
    c.is_alphanumeric() || " .,;:!?-–—()\"'„“‚‘’%&/€$@+*=#\r\t\u{7}§°".contains(c)
}

fn runs_utf16(data: &[u8]) -> String {
    let mut out = String::new();
    let mut run = String::new();
    for ch in data.chunks_exact(2) {
        let v = u16::from_le_bytes([ch[0], ch[1]]);
        match char::from_u32(v as u32) {
            Some(c) if readable(c) => run.push(c),
            _ => {
                if run.chars().filter(|c| c.is_alphabetic()).count() >= 6 {
                    out.push_str(&run);
                    out.push('\r');
                }
                run.clear();
            }
        }
    }
    if run.chars().filter(|c| c.is_alphabetic()).count() >= 6 {
        out.push_str(&run);
    }
    out
}

fn runs_8bit(data: &[u8]) -> String {
    let mut out = String::new();
    let mut run = String::new();
    for &b in data {
        let c = cp1252(b);
        if b >= 0x20 && readable(c) || b == b'\r' || b == b'\t' {
            run.push(c);
        } else {
            if run.chars().filter(|c| c.is_alphabetic()).count() >= 12 && run.contains(' ') {
                out.push_str(&run);
                out.push('\r');
            }
            run.clear();
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn make_zip(files: &[(&str, &[u8])]) -> Vec<u8> {
        let mut buf = Cursor::new(Vec::new());
        {
            let mut w = zip::ZipWriter::new(&mut buf);
            let opt = zip::write::SimpleFileOptions::default();
            for (name, data) in files {
                w.start_file(*name, opt).unwrap();
                w.write_all(data).unwrap();
            }
            w.finish().unwrap();
        }
        buf.into_inner()
    }

    #[test]
    fn kinds() {
        assert_eq!(kind("Angebot.DOCX", ""), "docx");
        assert_eq!(kind("liste.xls", ""), "sheet");
        assert_eq!(kind("x.bin", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"), "sheet");
        assert_eq!(kind("bild.png", "image/png"), "");
    }

    #[test]
    fn word_with_heading_bold_list_table_and_image() {
        let doc = r#"<?xml version="1.0"?><w:document xmlns:w="w" xmlns:a="a" xmlns:r="r"><w:body>
<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Angebot &amp; Preise</w:t></w:r></w:p>
<w:p><w:r><w:t xml:space="preserve">Sehr geehrter </w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>Herr Muster</w:t></w:r></w:p>
<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/></w:numPr></w:pPr><w:r><w:t>6 Kameras</w:t></w:r></w:p>
<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Pos</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>&lt;Preis&gt;</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
<w:p><w:r><w:drawing><a:blip r:embed="rId5"/></w:drawing></w:r></w:p>
</w:body></w:document>"#;
        let rels = r#"<Relationships><Relationship Id="rId5" Target="media/image1.png"/></Relationships>"#;
        let data = make_zip(&[("word/document.xml", doc.as_bytes()), ("word/_rels/document.xml.rels", rels.as_bytes()), ("word/media/image1.png", &[137, 80, 78, 71])]);
        let html = to_html("a.docx", "", &data, false).unwrap();
        assert!(html.contains("<h1>Angebot &amp; Preise</h1>"), "{html}");
        assert!(html.contains("Sehr geehrter <b>Herr Muster</b>"));
        assert!(html.contains("<ul><li>6 Kameras</li></ul>"));
        assert!(html.contains("<td><p>&lt;Preis&gt;</p></td>"));
        assert!(html.contains("<img src=\"data:image/png;base64,"));
        assert!(!html.contains("<script"));
    }

    #[test]
    fn spreadsheet_xlsx_two_sheets_with_numbers_and_dates() {
        let wb = r#"<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Kosten" sheetId="1" r:id="rId1"/><sheet name="Leer" sheetId="2" r:id="rId2"/></sheets></workbook>"#;
        let wbrels = r#"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/></Relationships>"#;
        let s1 = r#"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Kamera</t></is></c><c r="B1"><v>249.5</v></c></row></sheetData></worksheet>"#;
        let s2 = r#"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData/></worksheet>"#;
        let ct = r#"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/></Types>"#;
        let rootrels = r#"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#;
        let data = make_zip(&[
            ("[Content_Types].xml", ct.as_bytes()),
            ("_rels/.rels", rootrels.as_bytes()),
            ("xl/workbook.xml", wb.as_bytes()),
            ("xl/_rels/workbook.xml.rels", wbrels.as_bytes()),
            ("xl/worksheets/sheet1.xml", s1.as_bytes()),
            ("xl/worksheets/sheet2.xml", s2.as_bytes()),
        ]);
        let html = to_html("k.xlsx", "", &data, true).unwrap();
        assert!(html.contains(">Kosten</label>"), "{html}");
        assert!(html.contains(">Leer</label>"));
        assert!(html.contains("<td>Kamera</td>"));
        assert!(html.contains("<td class=\"num\">249,5</td>"));
    }

    #[test]
    fn excel_dates_and_numbers() {
        assert_eq!(excel_date(46006.0, false), "15.12.2025");
        assert_eq!(excel_date(46006.5, false), "15.12.2025 12:00");
        assert_eq!(number(3.0), "3");
        assert_eq!(number(0.25), "0,25");
        assert_eq!(col_name(0), "A");
        assert_eq!(col_name(27), "AB");
    }

    #[test]
    fn csv_with_semicolons_and_quotes() {
        let html = to_html("l.csv", "", "Name;Preis\n\"Müller; Hans\";12,50\n".as_bytes(), false).unwrap();
        assert!(html.contains("<th>Name</th>"));
        assert!(html.contains("<td>Müller; Hans</td>"), "{html}");
        assert!(html.contains("<td class=\"num\">12,50</td>"));
    }

    #[test]
    fn rtf_text_keeps_paragraphs_and_umlauts() {
        let rtf = r"{\rtf1\ansi{\fonttbl{\f0 Arial;}}{\*\generator Word;}\f0 Sehr geehrte Damen und Herren,\par Gr\'fc\'dfe aus K\u246?ln\par}";
        let html = to_html("b.rtf", "", rtf.as_bytes(), false).unwrap();
        assert!(html.contains("<p>Sehr geehrte Damen und Herren,</p>"), "{html}");
        assert!(html.contains("<p>Grüße aus Köln</p>"));
        assert!(!html.contains("Arial"));
    }

    #[test]
    fn pptx_slides_in_order() {
        let s = |t: &str| format!(r#"<p:sld xmlns:p="p" xmlns:a="a"><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>{t}</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>"#);
        let (a, b) = (s("Zwei"), s("Eins"));
        let data = make_zip(&[("ppt/slides/slide10.xml", a.as_bytes()), ("ppt/slides/slide2.xml", b.as_bytes())]);
        let html = to_html("f.pptx", "", &data, false).unwrap();
        let (i1, i2) = (html.find("Eins").unwrap(), html.find("Zwei").unwrap());
        assert!(i1 < i2);
        assert!(html.contains("Folie 1"));
    }

    #[test]
    fn odt_paragraphs() {
        let c = r#"<office:document-content xmlns:office="o" xmlns:text="t"><office:body><office:text><text:h>Titel</text:h><text:p>Hallo<text:s/>Welt</text:p></office:text></office:body></office:document-content>"#;
        let data = make_zip(&[("content.xml", c.as_bytes())]);
        let html = to_html("x.odt", "", &data, false).unwrap();
        assert!(html.contains("<h2>Titel</h2>"));
        assert!(html.contains("<p>Hallo Welt</p>"), "{html}");
    }

    #[test]
    fn old_doc_text_from_utf16() {
        let mut data = vec![0u8; 64];
        for u in "Sehr geehrte Frau Klug, anbei das Angebot.\r".encode_utf16() {
            data.extend_from_slice(&u.to_le_bytes());
        }
        data.extend_from_slice(&[0u8; 32]);
        let html = to_html("alt.doc", "", &data, false).unwrap();
        assert!(html.contains("Sehr geehrte Frau Klug, anbei das Angebot."), "{html}");
    }

    #[test]
    fn broken_file_gives_german_error() {
        assert!(to_html("a.docx", "", b"kein zip", false).unwrap_err().contains("beschädigt"));
    }
}
