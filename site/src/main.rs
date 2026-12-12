use std::path::{Path, PathBuf};

#[tokio::main]
async fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("build") => {
            let out = PathBuf::from(args.get(1).map_or("dist", String::as_str));
            let app = smidio_site::app();
            let report = app.build(&out).await.expect("build failed");
            relativize_site(&out).expect("could not rewrite links for GitHub Pages");
            println!("wrote {} files to {}", report.files.len(), out.display());
        }
        Some("serve") | None => {
            let addr = args.get(1).map_or("127.0.0.1:3000", String::as_str);
            let router = smidio_site::app().into_router().await.expect("prerender failed");
            let listener = tokio::net::TcpListener::bind(addr).await.expect("could not bind");
            println!("listening on http://{addr}");
            axum::serve(listener, router).await.unwrap();
        }
        Some(other) => {
            eprintln!("unknown command `{other}`; use `serve [addr]` or `build [dir]`");
            std::process::exit(2);
        }
    }
}

/// Perk emits root-absolute links (`/guide`, `/_perk/assets/…`). A GitHub
/// project site is served from `/smidio/`, so those URLs would miss the
/// repository prefix. Relative links work there and at the root of a local
/// preview.
fn relativize_site(dir: &Path) -> std::io::Result<()> {
    let mut files = Vec::new();
    collect_html(dir, &mut files)?;
    for path in files {
        let rel = path.strip_prefix(dir).unwrap_or(&path);
        let depth = rel.components().count().saturating_sub(1);
        let html = std::fs::read_to_string(&path)?;
        std::fs::write(&path, rewrite_root_urls(&html, depth))?;
    }
    Ok(())
}

fn collect_html(dir: &Path, out: &mut Vec<PathBuf>) -> std::io::Result<()> {
    for entry in std::fs::read_dir(dir)? {
        let path = entry?.path();
        if path.is_dir() {
            collect_html(&path, out)?;
        } else if path.extension().is_some_and(|ext| ext == "html") {
            out.push(path);
        }
    }
    Ok(())
}

fn rewrite_root_urls(html: &str, depth: usize) -> String {
    let mut out = String::with_capacity(html.len() + 32);
    let mut i = 0;
    while i < html.len() {
        if let Some(name) = attr_at(html, i) {
            let value_start = i + name.len() + 2;
            let value_end = html[value_start..].find('"').map_or(html.len(), |n| value_start + n);
            let value = &html[value_start..value_end];
            out.push_str(&html[i..value_start]);
            if is_root_relative(value) {
                out.push_str(&relativize_url(value, depth));
            } else {
                out.push_str(value);
            }
            i = value_end;
            continue;
        }
        let ch = html[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn attr_at(html: &str, i: usize) -> Option<&'static str> {
    for name in ["href", "src"] {
        if html[i..].starts_with(name)
            && html[i + name.len()..].starts_with("=\"")
            && i > 0
            && html[..i].chars().next_back().is_some_and(|c| c.is_ascii_whitespace())
        {
            return Some(name);
        }
    }
    None
}

fn is_root_relative(url: &str) -> bool {
    url.starts_with('/') && !url.starts_with("//")
}

fn relativize_url(url: &str, depth: usize) -> String {
    let (path, hash) = url.split_once('#').map_or((url, ""), |(p, h)| (p, h));
    let (path, query) = path.split_once('?').map_or((path, ""), |(p, q)| (p, q));
    let target = path.trim_end_matches('/').trim_start_matches('/');
    let mut out = String::new();
    for _ in 0..depth {
        out.push_str("../");
    }
    if target.is_empty() {
        if depth == 0 {
            out.push_str("./");
        }
    } else {
        out.push_str(target);
        let last = target.rsplit('/').next().unwrap_or(target);
        if !last.contains('.') {
            out.push('/');
        }
    }
    if !query.is_empty() {
        out.push('?');
        out.push_str(query);
    }
    if !hash.is_empty() {
        out.push('#');
        out.push_str(hash);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_root_page_keeps_links_beside_itself() {
        let html = r#"<a href="/">Home</a> <a href="/guide#presets">Guide</a> <link rel="stylesheet" href="/_perk/assets/x.css"> <script type="module" src="/_perk/assets/y.js"></script> <a href="https://github.com/nicholas-johnson/smidio">Source</a>"#;
        let out = rewrite_root_urls(html, 0);
        assert!(out.contains(r#"href="./""#), "{out}");
        assert!(out.contains(r#"href="guide/#presets""#), "{out}");
        assert!(out.contains(r#"href="_perk/assets/x.css""#), "{out}");
        assert!(out.contains(r#"src="_perk/assets/y.js""#), "{out}");
        assert!(out.contains("https://github.com/nicholas-johnson/smidio"), "{out}");
    }

    #[test]
    fn a_nested_page_walks_up_to_the_site_root() {
        let html = r#"<a href="/">Home</a><link rel="icon" href="/favicon.svg">"#;
        let out = rewrite_root_urls(html, 1);
        assert!(out.contains(r#"href="../""#), "{out}");
        assert!(out.contains(r#"href="../favicon.svg""#), "{out}");
    }
}
