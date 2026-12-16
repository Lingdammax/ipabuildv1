use anyhow::{bail, Result};
use chuni_pack::{
    build_delta_pack, build_mobile_authentic_pack, export_pack_archive, import_or_upgrade,
    verify_pack, MobilePackConfig, DEFAULT_DIST_DIR, DEFAULT_OGG_CACHE_DIR,
};
use clap::{ArgAction, Parser, Subcommand};
use std::path::PathBuf;

#[derive(Parser, Debug)]
#[command(
    name = "chuni-packer",
    version,
    about = "ChuniPort cross-version incremental & authentic mobile .chupack builder, upgrader & verifier"
)]
struct Cli {
    #[command(subcommand)]
    command: Commands,
}

#[derive(Subcommand, Debug)]
enum Commands {
    /// Incrementally import or upgrade a pack directory from a game dir, update dir, or .chupack archive
    Import {
        /// Source directory (data/A000 + option/A001..A999, single version dir, or .chupack archive)
        #[arg(long)]
        src: PathBuf,
        /// Destination pack directory (preserves user_data/ losslessly)
        #[arg(long)]
        dst: PathBuf,
        /// Optional path for atomic real-time progress JSON
        #[arg(long)]
        progress: Option<PathBuf>,
    },
    /// Build a delta .chupack zip archive containing only files added/changed relative to base
    DiffPack {
        /// Base pack_manifest.json, existing pack/game directory, or .chupack archive
        #[arg(long)]
        base: PathBuf,
        /// New source directory or .chupack archive
        #[arg(long)]
        src: PathBuf,
        /// Output .chupack archive path
        #[arg(long)]
        out: PathBuf,
        /// Optional path for atomic real-time progress JSON
        #[arg(long)]
        progress: Option<PathBuf>,
    },
    /// Verify pack_manifest.json SHA-256 checksums, loadability, forbidden binaries, and user_data integrity
    Verify {
        /// Unpacked pack directory or .chupack archive to verify
        #[arg(long)]
        pack: PathBuf,
    },
    /// Export an unpacked pack directory (excluding user_data/) into a portable .chupack zip
    /// (supports optional --transcode-ogg / --authentic-kit flags for mobile-ready packs)
    Export {
        /// Source unpacked pack directory or game root
        #[arg(long)]
        pack: PathBuf,
        /// Output .chupack archive path
        #[arg(long)]
        out: PathBuf,
        /// Optional path for atomic real-time progress JSON
        #[arg(long)]
        progress: Option<PathBuf>,
        /// Transcode song cue audio to 192kbps Ogg Vorbis (.ogg) inside the archive
        #[arg(long, action = ArgAction::SetTrue)]
        transcode_ogg: bool,
        /// Bundle authentic UI atlases, extracted UI/VFX kit, and authentic system audio kit
        #[arg(long, action = ArgAction::SetTrue)]
        authentic_kit: bool,
        /// Optional curated song/cosmetic JSON list (e.g. curated_40_songs.json)
        #[arg(long)]
        song_list: Option<PathBuf>,
        /// Distribution dir containing ui_atlas_manifest.json, extracted_ui_kit/, extracted_audio_kit/
        #[arg(long, default_value = DEFAULT_DIST_DIR)]
        dist_dir: PathBuf,
        /// Ogg Vorbis target bitrate in kbps
        #[arg(long, default_value_t = 192)]
        ogg_bitrate: u32,
        /// Number of parallel worker threads for audio transcoding
        #[arg(long)]
        jobs: Option<usize>,
        /// Also transcode and bundle chorus preview .ogg clips
        #[arg(long, action = ArgAction::SetTrue)]
        include_preview: bool,
        /// Persistent cache directory for transcoded .ogg audio
        #[arg(long, default_value = DEFAULT_OGG_CACHE_DIR)]
        audio_cache_dir: PathBuf,
        /// Omit raw .awb/.acb once .ogg succeeds (true/false, default: true)
        #[arg(long, default_value_t = true, default_missing_value = "true", num_args = 0..=1)]
        skip_raw_awb: bool,
        /// Optional path to audio_decoder.json config
        #[arg(long)]
        audio_config: Option<PathBuf>,
    },
    /// Build a full authentic mobile .chupack archive with pre-transcoded 192kbps .ogg audio,
    /// SurfRide UI atlases, extracted UI/VFX/Audio kits, and curated or full cosmetics
    MobilePack {
        /// Source CHUNITHM game root (e.g. E:/Game/mate) or unpacked pack directory
        #[arg(long)]
        game_root: PathBuf,
        /// Output .chupack zip archive path
        #[arg(long)]
        out: PathBuf,
        /// Optional curated song/cosmetic list JSON (omit to pack ALL enabled songs & cosmetics)
        #[arg(long)]
        song_list: Option<PathBuf>,
        /// Distribution dir containing ui_atlas_manifest.json, extracted_ui_kit/, extracted_audio_kit/
        #[arg(long, default_value = DEFAULT_DIST_DIR)]
        dist_dir: PathBuf,
        /// Target Ogg Vorbis bitrate in kbps (default: 192)
        #[arg(long, default_value_t = 192)]
        ogg_bitrate: u32,
        /// Number of parallel worker threads for audio transcoding (default: rayon thread count)
        #[arg(long)]
        jobs: Option<usize>,
        /// Also transcode & bundle chorus preview .ogg clips alongside each cue
        #[arg(long, action = ArgAction::SetTrue)]
        include_preview: bool,
        /// Persistent cache directory for already-transcoded .ogg audio files
        #[arg(long, default_value = DEFAULT_OGG_CACHE_DIR)]
        audio_cache_dir: PathBuf,
        /// Omit bulky raw .awb/.acb once .ogg transcoding succeeds (default: true)
        #[arg(long, default_value_t = true, default_missing_value = "true", num_args = 0..=1)]
        skip_raw_awb: bool,
        /// Enable Ogg Vorbis audio transcoding (default: true)
        #[arg(long, default_value_t = true, default_missing_value = "true", num_args = 0..=1)]
        transcode_ogg: bool,
        /// Bundle authentic UI atlases, extracted_ui_kit, dds/uvc, and extracted_audio_kit (default: true)
        #[arg(long, default_value_t = true, default_missing_value = "true", num_args = 0..=1)]
        authentic_kit: bool,
        /// Optional path to audio_decoder.json config
        #[arg(long)]
        audio_config: Option<PathBuf>,
        /// Optional path for atomic real-time progress JSON
        #[arg(long)]
        progress: Option<PathBuf>,
        /// Run full SHA-256 + LayeredVfs verification immediately after packing
        #[arg(long, action = ArgAction::SetTrue)]
        verify: bool,
    },
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    match cli.command {
        Commands::Import { src, dst, progress } => {
            let report = import_or_upgrade(&src, &dst, progress.as_deref())?;
            println!("{}", serde_json::to_string_pretty(&report)?);
        }
        Commands::DiffPack {
            base,
            src,
            out,
            progress,
        } => {
            let report = build_delta_pack(&base, &src, &out, progress.as_deref())?;
            println!("{}", serde_json::to_string_pretty(&report)?);
        }
        Commands::Verify { pack } => {
            let report = verify_pack(&pack)?;
            println!("{}", serde_json::to_string_pretty(&report)?);
            if !report.ok {
                bail!("pack verification failed ({} errors)", report.errors.len());
            }
        }
        Commands::Export {
            pack,
            out,
            progress,
            transcode_ogg,
            authentic_kit,
            song_list,
            dist_dir,
            ogg_bitrate,
            jobs,
            include_preview,
            audio_cache_dir,
            skip_raw_awb,
            audio_config,
        } => {
            if transcode_ogg || authentic_kit || song_list.is_some() {
                let cfg = MobilePackConfig {
                    game_root: pack,
                    out_archive: out,
                    song_list_path: song_list,
                    dist_dir: Some(dist_dir),
                    ogg_bitrate_kbps: ogg_bitrate,
                    jobs,
                    include_preview,
                    audio_cache_dir: Some(audio_cache_dir),
                    skip_raw_awb,
                    include_authentic_kit: authentic_kit,
                    transcode_ogg,
                    audio_decoder_config: audio_config,
                    progress_json_path: progress,
                };
                let report = build_mobile_authentic_pack(&cfg)?;
                println!("{}", serde_json::to_string_pretty(&report)?);
            } else {
                let report = export_pack_archive(&pack, &out, progress.as_deref())?;
                println!("{}", serde_json::to_string_pretty(&report)?);
            }
        }
        Commands::MobilePack {
            game_root,
            out,
            song_list,
            dist_dir,
            ogg_bitrate,
            jobs,
            include_preview,
            audio_cache_dir,
            skip_raw_awb,
            transcode_ogg,
            authentic_kit,
            audio_config,
            progress,
            verify,
        } => {
            let cfg = MobilePackConfig {
                game_root,
                out_archive: out.clone(),
                song_list_path: song_list,
                dist_dir: Some(dist_dir),
                ogg_bitrate_kbps: ogg_bitrate,
                jobs,
                include_preview,
                audio_cache_dir: Some(audio_cache_dir),
                skip_raw_awb,
                include_authentic_kit: authentic_kit,
                transcode_ogg,
                audio_decoder_config: audio_config,
                progress_json_path: progress,
            };
            let report = build_mobile_authentic_pack(&cfg)?;
            println!("{}", serde_json::to_string_pretty(&report)?);
            if verify {
                let vrep = verify_pack(&out)?;
                eprintln!("{}", serde_json::to_string_pretty(&vrep)?);
                if !vrep.ok {
                    bail!(
                        "post-pack verification failed ({} errors)",
                        vrep.errors.len()
                    );
                }
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use clap::Parser;

    #[test]
    fn test_cli_parses_all_required_subcommands() {
        let c1 = Cli::try_parse_from([
            "chuni-packer",
            "import",
            "--src",
            "in_dir",
            "--dst",
            "out_pack",
            "--progress",
            "prog.json",
        ])
        .unwrap();
        assert!(matches!(c1.command, Commands::Import { .. }));

        let c2 = Cli::try_parse_from([
            "chuni-packer",
            "diff-pack",
            "--base",
            "old/pack_manifest.json",
            "--src",
            "new_dir",
            "--out",
            "delta.chupack",
        ])
        .unwrap();
        assert!(matches!(c2.command, Commands::DiffPack { .. }));

        let c3 = Cli::try_parse_from(["chuni-packer", "verify", "--pack", "out_pack"]).unwrap();
        assert!(matches!(c3.command, Commands::Verify { .. }));

        let c4 = Cli::try_parse_from([
            "chuni-packer",
            "mobile-pack",
            "--game-root",
            "E:/Game/mate",
            "--out",
            "E:/ChuniPort/RELEASE/ChuniMate-Authentic-40Songs.chupack",
            "--song-list",
            "specs/curated_40_songs.json",
            "--dist-dir",
            "E:/ChuniPort/dist",
            "--ogg-bitrate",
            "192",
            "--jobs",
            "8",
            "--include-preview",
            "--audio-cache-dir",
            "E:/ChuniPort/toolchain/tmp/ogg_cache",
            "--skip-raw-awb",
            "true",
            "--verify",
        ])
        .unwrap();
        match c4.command {
            Commands::MobilePack {
                ogg_bitrate,
                jobs,
                include_preview,
                skip_raw_awb,
                transcode_ogg,
                authentic_kit,
                verify,
                ..
            } => {
                assert_eq!(ogg_bitrate, 192);
                assert_eq!(jobs, Some(8));
                assert!(include_preview);
                assert!(skip_raw_awb);
                assert!(transcode_ogg);
                assert!(authentic_kit);
                assert!(verify);
            }
            _ => panic!("expected MobilePack subcommand"),
        }

        let c5 = Cli::try_parse_from([
            "chuni-packer",
            "export",
            "--pack",
            "E:/Game/mate",
            "--out",
            "out.chupack",
            "--transcode-ogg",
            "--authentic-kit",
        ])
        .unwrap();
        match c5.command {
            Commands::Export {
                transcode_ogg,
                authentic_kit,
                ..
            } => {
                assert!(transcode_ogg);
                assert!(authentic_kit);
            }
            _ => panic!("expected Export subcommand"),
        }
    }

    #[test]
    fn test_cli_end_to_end_import_diff_export_verify() {
        let tmp = tempfile::tempdir().unwrap();
        let src_v250 = tmp.path().join("v250");
        let src_v260 = tmp.path().join("v260");
        let dst_pack = tmp.path().join("pack");
        let delta_out = tmp.path().join("delta.chupack");
        let full_out = tmp.path().join("full.chupack");
        let prog = tmp.path().join("prog.json");

        std::fs::create_dir_all(src_v250.join("data/A000")).unwrap();
        std::fs::write(
            src_v250.join("data/A000/data.conf"),
            "[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 0\n",
        )
        .unwrap();

        let rep1 = import_or_upgrade(&src_v250, &dst_pack, Some(&prog)).unwrap();
        assert_eq!(rep1.new_version.as_semver_string(), "2.50.00");

        std::fs::create_dir_all(src_v260.join("option/A999/music/music9001")).unwrap();
        std::fs::write(
            src_v260.join("option/A999/data.conf"),
            "[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 60\nVerRelease = 0\n",
        )
        .unwrap();
        std::fs::write(
            src_v260.join("option/A999/music/music9001/9001_03.c2s"),
            "VERSION\t1.15.00\n",
        )
        .unwrap();

        let drep = build_delta_pack(&dst_pack, &src_v260, &delta_out, None).unwrap();
        assert_eq!(drep.archived_files, 2);

        let rep2 = import_or_upgrade(&delta_out, &dst_pack, None).unwrap();
        assert_eq!(rep2.new_version.as_semver_string(), "2.60.00");

        let erep = export_pack_archive(&dst_pack, &full_out, None).unwrap();
        assert_eq!(erep.archived_files, 2);

        let vrep = verify_pack(&dst_pack).unwrap();
        assert!(vrep.ok);
        let zrep = verify_pack(&full_out).unwrap();
        assert!(zrep.ok);
    }
}
