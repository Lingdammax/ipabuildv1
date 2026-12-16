#![forbid(unsafe_code)]

use chuni_arcade_gfx::export_arcade_ui_kit;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::time::Instant;

fn main() {
    let start = Instant::now();
    let game_data_dir = std::env::args()
        .nth(1)
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("E:/Game/mate/data"));
    let out_kit_dir = std::env::args()
        .nth(2)
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("E:/ChuniPort/dist/extracted_ui_kit"));

    println!("Sweeping arcade corpus at {} ...", game_data_dir.display());
    println!("Exporting arcade UI kit to {} ...", out_kit_dir.display());

    let manifest = export_arcade_ui_kit(&game_data_dir, &out_kit_dir)
        .expect("export_arcade_ui_kit failed");

    let mut per_kit: BTreeMap<&str, usize> = BTreeMap::new();
    for entry in &manifest.sprites {
        *per_kit.entry(entry.kit.as_str()).or_insert(0) += 1;
    }

    let s = &manifest.corpus_stats;
    println!("=== Corpus Verification Summary ===");
    println!(
        "SVO: {} files, {} embedded DDS (0 errors)",
        s.svo_files_verified, s.svo_embedded_dds_verified
    );
    println!(
        "AFB: {} files, {} total DDS (0 errors)",
        s.afb_files_verified, s.afb_total_dds_verified
    );
    println!("UVC: {} standalone files (+ embedded verified)", s.uvc_files_verified);
    println!("DDS: {} standalone files (0 errors)", s.standalone_dds_files_verified);
    println!("=== Exported PNGs ({} total) ===", s.exported_png_count);
    for (kit, count) in &per_kit {
        println!("  {kit}: {count} PNGs");
    }
    println!(
        "Manifest written atomically to {}",
        out_kit_dir.join("arcade_gfx_manifest.json").display()
    );
    println!("Done in {:.2?}", start.elapsed());
}
