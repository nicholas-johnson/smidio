//! The Clip Tool site: a Perk app that prerenders to static files.

/// Routes compiled from `src/routes/**/*.perk`.
pub mod generated {
    include!(concat!(env!("OUT_DIR"), "/perk_generated.rs"));
}

pub struct AppState;

pub fn app() -> perk::App<AppState> {
    perk::App::new(generated::manifest(), AppState)
}
