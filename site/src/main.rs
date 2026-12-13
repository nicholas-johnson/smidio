use std::path::PathBuf;

#[tokio::main]
async fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("build") => {
            let out = PathBuf::from(args.get(1).map_or("dist", String::as_str));
            let app = app();
            let report = app.build(&out).await.expect("build failed");
            println!("wrote {} files to {}", report.files.len(), out.display());
        }
        Some("serve") | None => {
            let addr = args.get(1).map_or("127.0.0.1:3000", String::as_str);
            let router = app().into_router().await.expect("prerender failed");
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

/// `perk.toml` supplies `[build] base`, which `App::build` uses to rewrite
/// root paths. `serve` still emits them from the site root.
fn app() -> perk::App<clip_tool_site::AppState> {
    let config = perk::config!().unwrap_or_else(|e| {
        eprintln!("{e}");
        std::process::exit(2);
    });
    clip_tool_site::app().configure(&config)
}
