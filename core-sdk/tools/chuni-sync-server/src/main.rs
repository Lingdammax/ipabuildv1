use chuni_sync_server::{run_sync_server_blocking, SyncServerConfig};
use clap::Parser;
use std::path::PathBuf;

#[derive(Debug, Parser)]
#[command(
    name = "chuni-sync-server",
    version,
    about = "Clean-room lightweight HTTP/JSON/zlib + SQLite test sync server for ChuniPort Core SDK"
)]
struct Cli {
    /// Bind address in host:port form (default: 127.0.0.1:18080)
    #[arg(long, default_value = "127.0.0.1:18080")]
    bind: String,

    /// Optional port override (supports --port 0 for ephemeral OS-assigned port)
    #[arg(long)]
    port: Option<u16>,

    /// SQLite database file path (or `:memory:`)
    #[arg(long, default_value = "chuni_sync_server.db")]
    db: PathBuf,
}

fn main() {
    let cli = Cli::parse();
    let cfg = SyncServerConfig {
        bind: cli.bind,
        port: cli.port,
        db_path: cli.db,
    };
    if let Err(err) = run_sync_server_blocking(cfg) {
        eprintln!("chuni-sync-server error: {err}");
        std::process::exit(1);
    }
}
