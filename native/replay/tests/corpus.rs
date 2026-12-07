//! Corpus tests over real replays, a local check before each release: set
//! `ICARUS_REPLAY_CORPUS` to a directory of `.vrf` files (skipped otherwise).
//! Replays carry other players' account ids, so none is committed and CI
//! runs only the unit tests. Each decoded replay is checked against its own
//! Event chunks and against the rules of a match.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use icarus_replay::container::{self, MOVEMENT_RECORD_BYTES, MovementSample};
use icarus_replay::decode::Control;
use icarus_replay::{ErrorCode, header, oodle};
use serde_json::Value;
use vrf_container::{ChunkIterator, ChunkType, parse_event_chunk, parse_preamble};

fn corpus() -> Vec<PathBuf> {
    let Some(dir) = std::env::var_os("ICARUS_REPLAY_CORPUS") else {
        eprintln!(
            "corpus test skipped: the corpus suite is a local pre-release check;              set ICARUS_REPLAY_CORPUS to a folder of .vrf replays to run it"
        );
        return Vec::new();
    };
    let mut files: Vec<PathBuf> = std::fs::read_dir(dir)
        .expect("ICARUS_REPLAY_CORPUS is a directory")
        .map(|e| e.expect("readable").path())
        .filter(|p| p.extension().is_some_and(|e| e == "vrf"))
        .collect();
    files.sort();
    assert!(!files.is_empty(), "ICARUS_REPLAY_CORPUS holds no .vrf");
    files
}

/// Event chunks per group, read straight off the file.
fn event_counts(path: &Path) -> HashMap<String, usize> {
    let data = std::fs::read(path).unwrap();
    let preamble = parse_preamble(&data).unwrap();
    let mut chunks = ChunkIterator::new(&data, preamble.remaining_offset);
    let mut counts = HashMap::new();
    while let Some(c) = chunks.next_chunk().unwrap() {
        if c.chunk_type == ChunkType::Event {
            let payload = &data[c.data_offset..][..c.size_in_bytes as usize];
            *counts
                .entry(parse_event_chunk(payload).unwrap().group)
                .or_default() += 1;
        }
    }
    counts
}

#[test]
fn every_replay_probes_fast_without_decompressing() {
    for path in corpus() {
        let started = std::time::Instant::now();
        let probe = header::probe(&path).expect("probe");
        let elapsed = started.elapsed();
        eprintln!("{} probe {:?}", probe.id, elapsed);
        assert!(elapsed.as_millis() < 50, "{} took {elapsed:?}", probe.id);
        assert!(probe.supported, "{} build {}", probe.id, probe.build);
        assert_eq!(probe.decoder_version, header::DECODER_VERSION);
        // A custom game's observers are in the header too, with no agent.
        let agents = probe.players.iter().filter(|p| p.agent_id.is_some());
        assert_eq!(agents.count(), 10, "{}", probe.id);
    }
}

#[test]
fn a_build_without_a_decoder_reports_unsupported_compression() {
    for path in corpus().into_iter().take(1) {
        let err = icarus_replay::decode_file_with(&path, &oodle::Unavailable, Control::default())
            .expect_err("no decoder");
        assert_eq!(err.code, ErrorCode::UnsupportedCompression, "{err}");
        assert!(err.build.is_some());
    }
}

#[test]
fn every_replay_decodes_to_the_contract() {
    let (mut replays, mut flashes) = (0, 0);
    for path in corpus() {
        replays += 1;
        let started = std::time::Instant::now();
        let buffer = icarus_replay::decode_file(&path, Control::default()).expect("decode");
        let parts = container::read(&buffer).expect("container");
        assert_eq!(parts.format_version, 1);
        let doc: Value = serde_json::from_str(parts.json).expect("JSON");
        let id = doc["match"]["id"].as_str().unwrap().to_owned();
        eprintln!("{id} decoded in {:?}", started.elapsed());

        assert_eq!(doc["decoder"]["version"], header::DECODER_VERSION);
        assert_eq!(doc["quality"]["transformVerified"], true);
        assert_eq!(doc["quality"]["decodeErrors"], 0);

        // An observer of a custom game never has a body, so no agent, no team
        // and no movement; everyone else plays.
        let (players, observers): (Vec<&Value>, Vec<&Value>) = doc["players"]
            .as_array()
            .unwrap()
            .iter()
            .partition(|p| !p["characterGuids"].as_array().unwrap().is_empty());
        for o in &observers {
            assert!(o["agentId"].is_null() && o["team"].is_null(), "{id}: {o}");
        }
        let team: HashMap<&str, &str> = players
            .iter()
            .map(|p| (p["subject"].as_str().unwrap(), p["team"].as_str().unwrap()))
            .collect();
        let red = team.values().filter(|&&t| t == "Red").count();
        assert_eq!((red, team.len() - red), (5, 5), "{id}: teams");

        let rounds = doc["rounds"].as_array().unwrap();
        let kills = doc["kills"].as_array().unwrap();
        check_event_counts(&id, &event_counts(&path), rounds, kills);
        let format = Format::of(doc["match"]["gameMode"].as_str().unwrap_or(""));
        let format = check_score(&id, format, rounds);
        check_sides(&id, format, rounds, kills, &team);
        check_vitals(&id, &doc, rounds, kills, &team);
        check_movement(&id, &doc, parts.blob, &team);
        check_utility(&id, doc["utility"].as_array().unwrap());
        check_doors(&id, &doc, rounds);
        flashes += check_blinds(&id, &doc, &team);
        for c in doc["casts"].as_array().unwrap() {
            assert!(
                [3, 4, 5, 9].contains(&c["slot"].as_i64().unwrap()),
                "{id}: cast {c}"
            );
        }
    }
    // Flashes are common: a corpus with none means they stopped decoding.
    assert!(replays == 0 || flashes > 0, "no flash in the whole corpus");
}

/// Door moves start a real while into a round and last no longer than that
/// door takes. Lotus and Summit always have some, and a wall or a shutting
/// door, as on Ascent and Sunset, is all another map can have.
fn check_doors(id: &str, doc: &Value, rounds: &[Value]) {
    let map = doc["match"]["mapPath"].as_str().unwrap_or("");
    let moves = doc["doors"].as_array().unwrap();
    let elsewhere = |door: &&Value| {
        door["actor"] == "RespawningWallPlate"
            || door["actor"].as_str().unwrap().starts_with("WindowShield")
    };
    if !map.contains("/Jam/") && !map.contains("/Plummet/") {
        assert!(
            moves.iter().all(|door| elsewhere(&door)),
            "{id}: doors on {map}"
        );
    } else {
        assert!(!moves.is_empty(), "{id}: no door moved on {map}");
    }
    for door in moves {
        let (start, end) = (
            door["startMs"].as_i64().unwrap(),
            door["endMs"].as_i64().unwrap(),
        );
        let round = rounds
            .iter()
            .rev()
            .find(|r| r["startMs"].as_i64().unwrap() <= start)
            .expect("in a round");
        // A move ends by the next round's reset, which may cut it short.
        if let Some(next) = rounds
            .iter()
            .find(|r| r["startMs"].as_i64().unwrap() > start)
        {
            assert!(
                end <= next["startMs"].as_i64().unwrap() + 3000,
                "{id}: {door} runs into the next round"
            );
        }
        let lasts = end - start;
        let actor = door["actor"].as_str().unwrap();
        // A door shuts from a switch, which defenders can reach in the buy
        // phase, and nothing a round's start does reads as a move.
        if actor.starts_with("WindowShield") {
            assert!((1..=5100).contains(&lasts), "{id}: {door}");
            continue;
        }
        assert!(
            start - round["startMs"].as_i64().unwrap() > 3000,
            "{id}: {door}"
        );
        match actor {
            "RespawningWallPlate" => assert_eq!(lasts, 0, "{id}: {door}"),
            actor if actor.starts_with("Drawbridge") => {
                assert!((1..=12_000).contains(&lasts), "{id}: {door}")
            }
            actor if actor.starts_with("DescentBox") => {
                assert!((1..=3000).contains(&lasts), "{id}: {door}")
            }
            _ => panic!("{id}: unknown door {door}"),
        }
    }
}

/// Flashes belong to players, and each one wears off: a row of seconds is
/// followed by a 0 no later than its seconds (plus the few milliseconds the
/// clear takes to arrive), or sooner when the player dies or the round ends.
fn check_blinds(id: &str, doc: &Value, team: &HashMap<&str, &str>) -> usize {
    let blinds = doc["blinds"].as_object().unwrap();
    let mut flashes = 0;
    for (subject, rows) in blinds {
        assert!(
            team.contains_key(subject.as_str()),
            "{id}: flash on {subject}"
        );
        let rows = rows.as_array().unwrap();
        for (i, row) in rows.iter().enumerate() {
            let (time, seconds) = (row[0].as_i64().unwrap(), row[1].as_f64().unwrap());
            if seconds == 0.0 {
                continue;
            }
            flashes += 1;
            let clear = rows
                .get(i + 1)
                .unwrap_or_else(|| panic!("{id}: {subject}'s flash at {time} never ends"));
            let ends = time + (seconds * 1000.0).round() as i64;
            assert_eq!(clear[1].as_f64(), Some(0.0), "{id}: {subject} at {time}");
            assert!(
                clear[0].as_i64().unwrap() <= ends + 50,
                "{id}: {subject}'s {seconds} s flash at {time} clears at {}",
                clear[0]
            );
        }
    }
    flashes
}

/// One round per `roundStarted`, one kill per `characterDeath`, and every
/// plant, defuse and detonation the Event chunks record.
fn check_event_counts(
    id: &str,
    events: &HashMap<String, usize>,
    rounds: &[Value],
    kills: &[Value],
) {
    let count = |group: &str| events.get(group).copied().unwrap_or(0);
    let with = |key: &str| rounds.iter().filter(|r| !r[key].is_null()).count();
    assert_eq!(rounds.len(), count("roundStarted"), "{id}: rounds");
    assert_eq!(kills.len(), count("characterDeath"), "{id}: kills");
    assert_eq!(with("plant"), count("spikePlanted"), "{id}: plants");
    assert_eq!(with("defuse"), count("spikeDefused"), "{id}: defuses");
    assert_eq!(
        with("detonateMs"),
        count("spikeExploded"),
        "{id}: detonations"
    );
}

/// How a mode's match is won and when its sides switch.
#[derive(Clone, Copy)]
struct Format {
    /// Rounds a team needs to win.
    wins: u32,
    /// Rounds before the first side switch.
    half: usize,
    /// Tied at `wins - 1` each, rounds alternate sides until a two-round
    /// lead; without overtime the next round decides.
    overtime: bool,
}

impl Format {
    fn of(game_mode: &str) -> Self {
        if game_mode.contains("Swiftplay") {
            Self {
                wins: 5,
                half: 4,
                overtime: false,
            }
        } else {
            Self {
                wins: 13,
                half: 12,
                overtime: true,
            }
        }
    }
}

/// Winners follow the score: no round is played once a team has won the
/// match, and the last round decides the match unless it was surrendered or
/// the replay stops inside it. Returns the format the match was played in.
fn check_score(id: &str, format: Format, rounds: &[Value]) -> Format {
    let mut score: HashMap<&str, u32> = HashMap::from([("Red", 0), ("Blue", 0)]);
    let decided = |s: &HashMap<&str, u32>| {
        let (r, b) = (s["Red"], s["Blue"]);
        r.max(b) >= format.wins && (!format.overtime || r.abs_diff(b) >= 2)
    };
    for (i, r) in rounds.iter().enumerate() {
        assert_eq!(r["index"], i);
        assert!(
            r["startMs"].as_i64() <= r["endMs"].as_i64(),
            "{id} round {i}"
        );
        assert!(
            !decided(&score),
            "{id}: round {i} played after the match was won"
        );
        match r["winningTeam"].as_str() {
            Some(team) => *score.get_mut(team).expect("Red or Blue") += 1,
            None => assert_eq!(i, rounds.len() - 1, "{id}: round {i} has no winner"),
        }
    }
    let last = rounds.last().expect("a round");
    // A custom game can turn overtime off: tied at `wins - 1`, one round
    // decides, on the second half's sides.
    let (r, b) = (score["Red"], score["Blue"]);
    let sudden_death = format.overtime && r.max(b) == format.wins && r.abs_diff(b) == 1;
    assert!(
        decided(&score)
            || sudden_death
            || last["endReason"] == "surrender"
            || last["winningTeam"].is_null(),
        "{id}: the match ends undecided at {score:?}"
    );
    Format {
        overtime: format.overtime && !sudden_death,
        ..format
    }
}

/// Sides switch after the first half and every overtime round; the teams'
/// own acts agree: attackers plant, defenders defuse, no one kills a teammate.
fn check_sides(
    id: &str,
    format: Format,
    rounds: &[Value],
    kills: &[Value],
    team: &HashMap<&str, &str>,
) {
    let first = rounds[0]["attackingTeam"].as_str().unwrap();
    let half = format.half;
    for (i, r) in rounds.iter().enumerate() {
        let swapped = if i < half {
            false
        } else if i < 2 * half || !format.overtime {
            true
        } else {
            (i - 2 * half) % 2 == 1
        };
        let attackers = r["attackingTeam"].as_str().unwrap();
        assert_eq!(attackers != first, swapped, "{id}: round {i} attackers");
        let of = |v: &Value| team[v["subject"].as_str().expect("named")];
        if !r["plant"].is_null() {
            assert_eq!(of(&r["plant"]), attackers, "{id}: round {i} planter");
        }
        if !r["defuse"].is_null() {
            assert_ne!(of(&r["defuse"]), attackers, "{id}: round {i} defuser");
        }
    }
    for k in kills {
        let victim = team[k["victim"].as_str().unwrap()];
        if let Some(killer) = k["killer"].as_str() {
            assert_ne!(team[killer], victim, "{id}: team kill {k}");
        }
    }
}

/// Every player opens every round at 100 health and lies at 0 after each
/// death; nothing is negative or unknown.
fn check_vitals(
    id: &str,
    doc: &Value,
    rounds: &[Value],
    kills: &[Value],
    team: &HashMap<&str, &str>,
) {
    let rows = |subject: &str| -> Vec<(i64, f64, f64)> {
        doc["vitals"][subject]
            .as_array()
            .unwrap_or_else(|| panic!("{id}: no vitals for {subject}"))
            .iter()
            .map(|r| {
                (
                    r[0].as_i64().unwrap(),
                    r[1].as_f64().unwrap(),
                    r[2].as_f64().unwrap(),
                )
            })
            .collect()
    };
    let at = |rows: &[(i64, f64, f64)], t: i64| rows.iter().rev().find(|r| r.0 <= t).copied();
    for &subject in team.keys() {
        let rows = rows(subject);
        assert!(
            rows.iter().all(|r| r.1 >= 0.0 && r.2 >= 0.0),
            "{id} {subject}"
        );
        for r in rounds {
            let start = r["startMs"].as_i64().unwrap();
            assert!(
                rows.iter().any(|&(t, h, _)| t == start && h == 100.0),
                "{id} {subject}: round {} opens without a full-health row",
                r["index"]
            );
        }
    }
    for k in kills {
        let victim = k["victim"].as_str().unwrap();
        // The death's damage call follows its event by a few milliseconds.
        let t = k["timeMs"].as_i64().unwrap() + 100;
        assert_eq!(at(&rows(victim), t).map(|r| r.1), Some(0.0), "{id}: {k}");
    }
}

/// Every player moves and no observer does; each span is in bounds, sorted,
/// and signed in pitch.
fn check_movement(id: &str, doc: &Value, blob: &[u8], team: &HashMap<&str, &str>) {
    let movement = doc["movement"].as_object().unwrap();
    for (subject, span) in movement {
        let offset = span["offset"].as_u64().unwrap() as usize;
        let count = span["count"].as_u64().unwrap() as usize;
        // An observer's span is empty.
        assert_eq!(
            count > 0,
            team.contains_key(subject.as_str()),
            "{id} {subject}: movement only for players"
        );
        let bytes = &blob[offset..offset + count * MOVEMENT_RECORD_BYTES];
        let mut last = i32::MIN;
        for record in bytes.chunks(MOVEMENT_RECORD_BYTES) {
            let s = MovementSample::read(record);
            assert!(s.time_ms >= last, "{id} {subject}: unsorted");
            assert!((-180.0..=180.0).contains(&s.pitch), "{id} {subject}: {s:?}");
            last = s.time_ms;
        }
    }
}

/// Paths run inside the actor's life at no more than 10 Hz; shapes start
/// where their actor is, and a Trapwire reaches its far anchor along its yaw.
fn check_utility(id: &str, utility: &[Value]) {
    let asset = |u: &Value| {
        let path = u["classPath"].as_str().unwrap();
        path.rsplit('/')
            .next()
            .unwrap()
            .split('.')
            .next()
            .unwrap()
            .to_owned()
    };
    let xy = |v: &Value| (v[0].as_f64().unwrap(), v[1].as_f64().unwrap());
    let far = |a: (f64, f64), b: (f64, f64)| (a.0 - b.0).hypot(a.1 - b.1);
    for u in utility {
        let (spawn, end) = (u["spawnMs"].as_f64().unwrap(), u["endMs"].as_f64());
        let path = u["path"].as_array().map_or(&[][..], Vec::as_slice);
        assert!(
            path.iter().all(|p| p[0].is_i64()),
            "{id}: path time not an integer {u}"
        );
        let times: Vec<f64> = path.iter().map(|p| p[0].as_f64().unwrap()).collect();
        assert!(
            times
                .iter()
                .all(|&t| t >= spawn && end.is_none_or(|e| t <= e)),
            "{id}: path outside its life {u}"
        );
        assert!(
            times.windows(2).rev().skip(1).all(|w| w[1] - w[0] >= 100.0),
            "{id}: path above 10 Hz {u}"
        );
        let points = u["points"].as_array().map_or(&[][..], Vec::as_slice);
        let at = xy(&u["position"]);
        match asset(u).as_str() {
            "GameObject_Gumshoe_E_TripWire" => {
                assert_eq!(points.len(), 1, "{id}: Trapwire far end {u}");
                let (x, y) = xy(&points[0]);
                let toward = (y - at.1).atan2(x - at.0).to_degrees();
                let off = (toward - u["yaw"].as_f64().unwrap()).rem_euclid(360.0);
                assert!(off.min(360.0 - off) < 1.0, "{id}: Trapwire yaw {u}");
            }
            "GameObject_Nox_Wall" | "GameObject_Sprinter_4_Tunnel" => {
                assert!(points.len() >= 2, "{id}: wall points {u}");
                assert!(far(xy(&points[0]), at) < 1.0, "{id}: wall start {u}");
            }
            "GameObject_CableJamRoot" => {
                assert!((1..=4).contains(&points.len()), "{id}: mesh arms {u}");
            }
            _ => {}
        }
    }
}

/// The guard's measure on every replay read with its own transform: far from
/// both thresholds, so neither a quiet match nor a busy one trips it.
#[test]
fn every_replay_passes_the_guard_with_margin() {
    let decompressor = oodle::default_decompressor();
    for path in corpus() {
        let data = std::fs::read(&path).unwrap();
        let build = header::probe(&path).unwrap().build;
        let (verdict, sample) =
            icarus_replay::measure_guard(&data, &build, decompressor.as_ref()).unwrap();
        eprintln!(
            "{}: {:.1}% zero bytes, {:.1}% bits set over {} bytes of {} payloads",
            path.file_name().unwrap().to_string_lossy(),
            verdict.zero_share * 100.0,
            verdict.bit_density * 100.0,
            sample.bytes,
            sample.payloads
        );
        assert!(verdict.verified);
        assert!(
            verdict.zero_share > 2.0 * icarus_replay::guard::MIN_ZERO_SHARE,
            "{verdict:?}"
        );
        assert!(
            verdict.bit_density < icarus_replay::guard::MAX_BIT_DENSITY - 0.05,
            "{verdict:?}"
        );
    }
}

/// A transform that is registered but wrong for the file decodes into noise;
/// the guard must refuse it rather than return an empty replay.
#[test]
fn a_wrong_transform_fails_the_guard() {
    let decompressor = oodle::default_decompressor();
    for path in corpus().into_iter().take(2) {
        let data = std::fs::read(&path).unwrap();
        let build = header::probe(&path).unwrap().build;
        let wrong = if build == "++Ares-Core+release-13.01" {
            "++Ares-Core+release-13.02"
        } else {
            "++Ares-Core+release-13.01"
        };
        let err =
            icarus_replay::decode_bytes(&data, wrong, decompressor.as_ref(), Control::default())
                .expect_err("a wrong transform must not decode");
        eprintln!("{}: {}", path.display(), err.message);
        assert_eq!(err.code, ErrorCode::TransformCheckFailed, "{err}");
    }
}

#[test]
fn cancel_stops_a_decode() {
    for path in corpus().into_iter().take(1) {
        let cancel = std::sync::atomic::AtomicU32::new(1);
        let err = icarus_replay::decode_file(
            &path,
            Control {
                progress: None,
                cancel: Some(&cancel),
            },
        )
        .expect_err("cancelled");
        assert_eq!(err.code, ErrorCode::Cancelled);
        assert!(err.build.is_some(), "the header was read");
    }
}

#[test]
fn progress_reaches_done() {
    for path in corpus().into_iter().take(1) {
        let progress = std::sync::atomic::AtomicU32::new(0);
        icarus_replay::decode_file(
            &path,
            Control {
                progress: Some(&progress),
                cancel: None,
            },
        )
        .unwrap();
        assert_eq!(progress.load(std::sync::atomic::Ordering::Relaxed), 10_000);
    }
}
