use crate::config::AudioDecoderConfig;
use chuni_types::{ChuniError, ChuniResult};
use std::ffi::OsString;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

#[cfg(windows)]
use std::os::windows::process::CommandExt;

#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

/// Order candidate inputs for `vgmstream-cli`: prefer `.awb` and known stream containers
/// over `.acb` cue sheets (since CRI `.acb` without embedded subsongs delegates to `.awb`).
pub fn sort_inputs_for_vgmstream(inputs: &[PathBuf]) -> Vec<PathBuf> {
    let mut existing: Vec<PathBuf> = inputs.iter().filter(|p| p.is_file()).cloned().collect();
    existing.sort_by_key(|p| {
        let ext = p
            .extension()
            .and_then(|e| e.to_str())
            .map(|s| s.to_ascii_lowercase())
            .unwrap_or_default();
        match ext.as_str() {
            "awb" => 0,
            "hca" | "adx" | "fsb" | "brstm" | "bfstm" | "bcstm" => 1,
            "ogg" | "oga" => 2,
            "flac" => 3,
            "mp3" => 4,
            "wav" | "wave" => 5,
            "acb" => 6,
            _ => 7,
        }
    });
    existing
}

/// Order candidate inputs for `ffmpeg`: enforce `.ogg > .flac > .mp3 > .wav > .awb > .acb`.
pub fn sort_inputs_for_ffmpeg(inputs: &[PathBuf]) -> Vec<PathBuf> {
    let mut existing: Vec<PathBuf> = inputs.iter().filter(|p| p.is_file()).cloned().collect();
    existing.sort_by_key(|p| {
        let ext = p
            .extension()
            .and_then(|e| e.to_str())
            .map(|s| s.to_ascii_lowercase())
            .unwrap_or_default();
        match ext.as_str() {
            "ogg" | "oga" => 0,
            "flac" => 1,
            "mp3" => 2,
            "wav" | "wave" => 3,
            "m4a" | "aac" | "opus" | "wma" | "webm" | "mp4" => 4,
            "awb" | "hca" | "adx" => 5,
            "acb" => 6,
            _ => 7,
        }
    });
    existing
}

/// Build safe argv for `ffmpeg` Ogg Vorbis encoding (`-c:a libvorbis -b:a <bitrate>k -ar 48000 -ac 2`),
/// with zero shell involvement.
pub fn build_ffmpeg_ogg_args(
    input_path: &Path,
    out_ogg_path: &Path,
    sample_rate: u32,
    channels: u16,
    bitrate_kbps: u32,
) -> Vec<OsString> {
    let sr = sample_rate.max(8_000);
    let ch = channels.max(1);
    let br = bitrate_kbps.clamp(64, 500);
    vec![
        OsString::from("-nostdin"),
        OsString::from("-hide_banner"),
        OsString::from("-loglevel"),
        OsString::from("error"),
        OsString::from("-y"),
        OsString::from("-i"),
        input_path.as_os_str().to_os_string(),
        OsString::from("-vn"),
        OsString::from("-c:a"),
        OsString::from("libvorbis"),
        OsString::from("-b:a"),
        OsString::from(format!("{br}k")),
        OsString::from("-ar"),
        OsString::from(sr.to_string()),
        OsString::from("-ac"),
        OsString::from(ch.to_string()),
        OsString::from("-f"),
        OsString::from("ogg"),
        out_ogg_path.as_os_str().to_os_string(),
    ]
}

/// Build safe argv for `vgmstream-cli` (zero shell involvement).
pub fn build_vgmstream_args(
    cfg: &AudioDecoderConfig,
    input_path: &Path,
    out_wav_path: &Path,
) -> Vec<OsString> {
    let mut args = Vec::with_capacity(cfg.vgmstream_args.len() + 2);
    let mut saw_out = false;
    let mut saw_in = false;

    for token in &cfg.vgmstream_args {
        if token == "{out_wav}" {
            args.push(out_wav_path.as_os_str().to_os_string());
            saw_out = true;
        } else if token == "{input}" {
            args.push(input_path.as_os_str().to_os_string());
            saw_in = true;
        } else if token.contains("{out_wav}") || token.contains("{input}") {
            let replaced = token
                .replace("{out_wav}", &out_wav_path.to_string_lossy())
                .replace("{input}", &input_path.to_string_lossy());
            args.push(OsString::from(replaced));
            if token.contains("{out_wav}") {
                saw_out = true;
            }
            if token.contains("{input}") {
                saw_in = true;
            }
        } else {
            args.push(OsString::from(token));
        }
    }

    if !saw_out {
        args.push(OsString::from("-o"));
        args.push(out_wav_path.as_os_str().to_os_string());
    }
    if !saw_in {
        args.push(input_path.as_os_str().to_os_string());
    }

    args
}

/// Build safe argv for `ffmpeg` (zero shell involvement).
/// Supports both template-style `ffmpeg_args` (with `{input}` / `{out_wav}`) and
/// output-option-only `ffmpeg_args` (such as `E:/ChuniPort/contracts/audio_decoder.json`).
pub fn build_ffmpeg_args(
    cfg: &AudioDecoderConfig,
    input_path: &Path,
    out_wav_path: &Path,
) -> Vec<OsString> {
    let has_placeholders = cfg
        .ffmpeg_args
        .iter()
        .any(|a| a.contains("{input}") || a.contains("{out_wav}"));

    if has_placeholders {
        let mut args = Vec::with_capacity(cfg.ffmpeg_args.len() + 5);
        args.push(OsString::from("-nostdin"));
        args.push(OsString::from("-hide_banner"));
        args.push(OsString::from("-loglevel"));
        args.push(OsString::from("error"));
        for token in &cfg.ffmpeg_args {
            if token == "{input}" {
                args.push(input_path.as_os_str().to_os_string());
            } else if token == "{out_wav}" {
                args.push(out_wav_path.as_os_str().to_os_string());
            } else {
                let replaced = token
                    .replace("{input}", &input_path.to_string_lossy())
                    .replace("{out_wav}", &out_wav_path.to_string_lossy());
                args.push(OsString::from(replaced));
            }
        }
        return args;
    }

    let mut args = vec![
        OsString::from("-nostdin"),
        OsString::from("-hide_banner"),
        OsString::from("-loglevel"),
        OsString::from("error"),
        OsString::from("-y"),
        OsString::from("-i"),
        input_path.as_os_str().to_os_string(),
    ];

    let mut has_ar = false;
    let mut has_ac = false;
    let mut has_codec = false;
    for token in &cfg.ffmpeg_args {
        if token == "-y" {
            continue;
        }
        if token == "-ar" {
            has_ar = true;
        } else if token == "-ac" {
            has_ac = true;
        } else if token == "-c:a" || token == "-acodec" {
            has_codec = true;
        }
        args.push(OsString::from(token));
    }

    if !has_ar {
        args.push(OsString::from("-ar"));
        args.push(OsString::from(cfg.sample_rate.to_string()));
    }
    if !has_ac {
        args.push(OsString::from("-ac"));
        args.push(OsString::from(cfg.channels.to_string()));
    }
    if !has_codec {
        args.push(OsString::from("-c:a"));
        args.push(OsString::from(&cfg.pcm_codec));
    }

    args.push(OsString::from("-f"));
    args.push(OsString::from("wav"));
    args.push(out_wav_path.as_os_str().to_os_string());
    args
}

/// Spawn an external decoder executable directly (NEVER through a shell) with a hard timeout.
pub fn run_cli_with_timeout(
    exe_path: &Path,
    args: &[OsString],
    timeout: Duration,
) -> ChuniResult<()> {
    let mut cmd = Command::new(exe_path);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped());

    #[cfg(windows)]
    {
        cmd.creation_flags(CREATE_NO_WINDOW);
    }

    let mut child = cmd.spawn().map_err(|e| {
        ChuniError::Media(format!(
            "failed to spawn external decoder {}: {e}",
            exe_path.display()
        ))
    })?;

    // Drain stderr on a tiny helper thread so child cannot block on a full pipe buffer.
    let stderr_handle = child.stderr.take().map(|mut pipe| {
        std::thread::spawn(move || {
            let mut buf = Vec::new();
            let mut limited = pipe.by_ref().take(4096);
            let _ = limited.read_to_end(&mut buf);
            // Keep draining any remaining bytes silently so child doesn't block.
            let mut sink = [0u8; 512];
            while let Ok(n) = pipe.read(&mut sink) {
                if n == 0 {
                    break;
                }
            }
            String::from_utf8_lossy(&buf).trim().to_string()
        })
    });

    let start = Instant::now();
    let status = loop {
        match child.try_wait() {
            Ok(Some(st)) => break st,
            Ok(None) => {
                if start.elapsed() >= timeout {
                    let _ = child.kill();
                    let _ = child.wait();
                    if let Some(h) = stderr_handle {
                        let _ = h.join();
                    }
                    return Err(ChuniError::Media(format!(
                        "external decoder {} timed out after {}s",
                        exe_path.display(),
                        timeout.as_secs()
                    )));
                }
                std::thread::sleep(Duration::from_millis(15));
            }
            Err(e) => {
                let _ = child.kill();
                let _ = child.wait();
                if let Some(h) = stderr_handle {
                    let _ = h.join();
                }
                return Err(ChuniError::Media(format!(
                    "failed waiting on external decoder {}: {e}",
                    exe_path.display()
                )));
            }
        }
    };

    let stderr_msg = stderr_handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();

    if status.success() {
        Ok(())
    } else {
        let code = status
            .code()
            .map(|c| c.to_string())
            .unwrap_or_else(|| "signal".to_string());
        let detail = if stderr_msg.is_empty() {
            format!("exit code {code}")
        } else {
            format!("exit code {code}: {stderr_msg}")
        };
        Err(ChuniError::Media(format!(
            "external decoder {} failed ({detail})",
            exe_path.display()
        )))
    }
}

/// Spawn an external CLI executable directly (no shell) with a hard timeout and capture stdout.
/// Both stdout and stderr are drained concurrently to prevent OS pipe deadlocks.
pub fn run_cli_capture_stdout_with_timeout(
    exe_path: &Path,
    args: &[OsString],
    timeout: Duration,
    max_stdout_bytes: usize,
) -> ChuniResult<String> {
    let mut cmd = Command::new(exe_path);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    #[cfg(windows)]
    {
        cmd.creation_flags(CREATE_NO_WINDOW);
    }

    let mut child = cmd.spawn().map_err(|e| {
        ChuniError::Media(format!(
            "failed to spawn external decoder {}: {e}",
            exe_path.display()
        ))
    })?;

    let stdout_handle = child.stdout.take().map(|mut pipe| {
        std::thread::spawn(move || {
            let mut buf = Vec::new();
            let mut limited = pipe.by_ref().take(max_stdout_bytes as u64);
            let _ = limited.read_to_end(&mut buf);
            let mut sink = [0u8; 1024];
            while let Ok(n) = pipe.read(&mut sink) {
                if n == 0 {
                    break;
                }
            }
            String::from_utf8_lossy(&buf).into_owned()
        })
    });

    let stderr_handle = child.stderr.take().map(|mut pipe| {
        std::thread::spawn(move || {
            let mut buf = Vec::new();
            let mut limited = pipe.by_ref().take(4096);
            let _ = limited.read_to_end(&mut buf);
            let mut sink = [0u8; 512];
            while let Ok(n) = pipe.read(&mut sink) {
                if n == 0 {
                    break;
                }
            }
            String::from_utf8_lossy(&buf).trim().to_string()
        })
    });

    let start = Instant::now();
    let status = loop {
        match child.try_wait() {
            Ok(Some(st)) => break st,
            Ok(None) => {
                if start.elapsed() >= timeout {
                    let _ = child.kill();
                    let _ = child.wait();
                    if let Some(h) = stdout_handle {
                        let _ = h.join();
                    }
                    if let Some(h) = stderr_handle {
                        let _ = h.join();
                    }
                    return Err(ChuniError::Media(format!(
                        "external decoder {} timed out after {}s",
                        exe_path.display(),
                        timeout.as_secs()
                    )));
                }
                std::thread::sleep(Duration::from_millis(15));
            }
            Err(e) => {
                let _ = child.kill();
                let _ = child.wait();
                if let Some(h) = stdout_handle {
                    let _ = h.join();
                }
                if let Some(h) = stderr_handle {
                    let _ = h.join();
                }
                return Err(ChuniError::Media(format!(
                    "failed waiting on external decoder {}: {e}",
                    exe_path.display()
                )));
            }
        }
    };

    let stdout_text = stdout_handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();
    let stderr_text = stderr_handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();

    if status.success() || !stdout_text.is_empty() {
        Ok(stdout_text)
    } else {
        Err(ChuniError::Media(format!(
            "external decoder {} failed: {stderr_text}",
            exe_path.display()
        )))
    }
}
