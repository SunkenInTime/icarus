//! Code vendored from vrfkit f9f64f5 (v0.7.0 + PR #90, Apache-2.0; NOTICE.md), kept
//! apart from ours so a vrfkit bump is a readable diff: re-copy the source
//! files over these and re-apply the edits listed here.
//!
//! - `sink/*.rs`: `crates/vrfkit/src/sink/`, verbatim except `crate::sink::`
//!   paths spelled `crate::vendor::sink::` and the CLI's `export` feature gates
//!   removed (we always want `ChannelState::players`), then `cargo fmt`,
//!   which rewraps lines the longer paths overflow.
//! - `pass.rs`: `crates/vrfkit/src/pass.rs`, cut to the per-packet walk; the
//!   chunk loop, checkpoint scope and helper thread are ours (`crate::decode`).
//! - `frame.rs`: `crates/vrf-frame/src/lib.rs` and `sections.rs`'s
//!   `walk_demo_frames`, with a hook ahead of each frame's ExportData (where
//!   `crate::limits` budgets the schema) and callbacks that can stop the walk.
//!
//! Lints are relaxed here only: the vendored code builds under vrfkit's own
//! toolchain policy, not ours.

#![allow(dead_code, unused_imports, clippy::all, clippy::pedantic)]

pub mod frame;
pub mod pass;
pub mod sink;
