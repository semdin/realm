//! The Morhal Well's machinery on its map server: the cage lifts ride by
//! weight, and the Gaze marks those its light falls on.
//!
//! A docked cage rides to its other dock once someone has stood in it a
//! moment with weight enough: two riders, or one and the counterweight (a
//! slower ride). The counterweight hangs on a hook by the upper dock; standing
//! at it a moment swings it into the cage, where it rides until the cage is
//! back above and empty. An empty cage below climbs back by itself, so the
//! rest of a party can follow. Every ride and swing is scheduled a moment
//! ahead and told to the copy's players, like a gate.
//!
//! The Gaze (realm_sim::gaze) turns its beam over one gallery at a time; a
//! player it lights with nothing solid between is Marked: the run's creatures
//! near come for them and a chain of light jerks them out of their cover,
//! toward the shaft.
//!
//! The souls the Pallids keep (dungeons.json `souls`): a cell opens to a
//! player who stands at it a moment; its soul follows them a while. A
//! following soul takes a Pallid's kiss in their place, veils them once from
//! the Gaze and stands in a cage as a second rider; every soul freed feeds
//! the party's Spark (shorter despair, harder blows on the run's bosses).
//!
//! The Choir (a step's `choir`): singers rooted on different rings. Once one
//! falls the rest must fall within the window, longer the fewer the party,
//! or the living raise the fallen; a following soul holds one voice once.

use bevy_ecs::prelude::*;
use realm_proto::control::ServerMsg;
use realm_rules::dungeons::{Choir, DungeonDef, Mirror, SpawnEntry};
use realm_sim::lifts::Ride;
use realm_sim::{SIM_HZ, Vec3};

use super::dungeon::{GATE_LEAD, offset_of};
use super::{Mob, MobMode, Player, Sim, planar_distance};

/// Riders must stand in a docked cage this long before it rides.
const BOARD_TICKS: u32 = SIM_HZ;
/// An empty cage at the lower dock climbs back after this.
const RETURN_TICKS: u32 = 8 * SIM_HZ;
/// Standing at the counterweight this long swings it into the cage.
const PUSH_TICKS: u32 = 3 * SIM_HZ / 2;
const PUSH_REACH: f32 = 1.8;
/// The Gaze looks every this many ticks.
const GAZE_EVERY: u32 = 3;
const MARK_TICKS: u32 = 8 * SIM_HZ;
/// The run's creatures this near a newly Marked player come for them.
const GUARD_CALL: f32 = 36.0;
/// The chain's jerk toward the shaft.
const CHAIN_PULL: f32 = 7.5;

/// How long a veil from the Gaze lasts.
const VEIL_TICKS: u32 = 5 * SIM_HZ;

/// The Warden's floor in a run: when it gives way (0: it stands), when the
/// souls rose against him (0: not yet) and their next strike.
#[derive(Clone, Copy, Default)]
pub(super) struct MirrorState {
    pub open_tick: u32,
    pub rise_tick: u32,
    pub next_strike: u32,
}

/// The Choir of a run.
pub(super) struct ChoirState {
    pub step: usize,
    /// The singers (indices into the run's creatures) and their spots.
    pub singers: Vec<usize>,
    pub spots: Vec<Vec3>,
    pub entry: SpawnEntry,
    pub window: u32,
    pub hold: u32,
    /// When the rest must have fallen by (once one has).
    pub window_end: Option<u32>,
    pub held: bool,
    pub done: bool,
}

/// What the server watches on one cage between ticks.
#[derive(Clone, Default)]
pub(super) struct LiftWatch {
    /// Weight enough has stood in it since.
    loaded_since: Option<u32>,
    /// Empty at the lower dock since.
    empty_since: Option<u32>,
    /// Who stands at the counterweight, and since when.
    pusher: Option<(Entity, u32)>,
}

/// The well's machinery on this map (empty on any other).
#[derive(Default)]
pub(super) struct Well {
    pub gaze: Option<realm_sim::gaze::Gaze>,
    watch: Vec<LiftWatch>,
}

impl Sim {
    /// This dungeon map's Gaze (maps.json map `gaze`).
    pub fn set_gaze(&mut self, gaze: Option<realm_sim::gaze::Gaze>) {
        self.well.gaze = gaze;
    }

    pub(super) fn tick_well(&mut self) {
        if !self.instanced {
            return;
        }
        self.tick_lifts();
        if self.tick.is_multiple_of(GAZE_EVERY) {
            self.tick_gaze();
        }
    }

    /// Tells copy `copy`'s players.
    fn tell_copy(&mut self, copy: u8, msg: &ServerMsg) {
        for (_, conn) in self.in_copy(copy) {
            self.send_control(conn, msg);
        }
    }

    fn tick_lifts(&mut self) {
        let n = self.gates.lifts.len();
        if n == 0 {
            return;
        }
        if self.well.watch.len() != n {
            self.well.watch = vec![LiftWatch::default(); n];
        }
        let tick = self.tick;
        let now = f64::from(tick);
        let bodies: Vec<(Entity, Vec3)> = self
            .clients
            .values()
            .filter_map(|c| {
                let p = self.world.get::<Player>(c.entity)?;
                (p.dead_until == 0).then_some((c.entity, p.body.pos))
            })
            .collect();
        for i in 0..n {
            let lift = &self.gates.lifts[i];
            let pending_weight = lift.weights.last().is_some_and(|(t, _)| *t > tick);
            let dock = if lift.busy_until() > tick || pending_weight {
                None
            } else {
                lift.docked_at(tick)
            };
            let Some(dock) = dock else {
                self.well.watch[i] = LiftWatch::default();
                continue;
            };
            // a soul following a rider stands in the cage with them
            let riders = bodies
                .iter()
                .filter(|(_, p)| lift.inside(now, *p))
                .map(|(e, _)| {
                    1 + self
                        .world
                        .get::<Player>(*e)
                        .map_or(0, |p| p.afflictions.soul_count(tick).min(1))
                })
                .sum::<usize>();
            let weighted = lift.weighted(tick);
            let (copy, id) = (lift.copy, lift.id.clone());
            // The counterweight goes back on its hook once the cage it rode
            // down in is above again and empty.
            let since_weight = lift.weights.last().map_or(0, |(t, _)| *t);
            let came_back = lift
                .rides
                .last()
                .is_some_and(|r| r.from == 1 && r.start > since_weight);
            if dock == 0 && weighted && riders == 0 && came_back {
                self.swing_weight(i, false);
                continue;
            }
            // Someone at the hook swings the counterweight in.
            let lift = &self.gates.lifts[i];
            if dock == 0
                && !weighted
                && let Some(hook) = lift.counterweight
            {
                let at = bodies.iter().find(|(_, p)| {
                    planar_distance(*p, hook) <= PUSH_REACH && (p.y - hook.y).abs() < 2.5
                });
                let w = &mut self.well.watch[i];
                match (at, w.pusher) {
                    (Some((e, _)), Some((who, since))) if *e == who => {
                        if tick >= since + PUSH_TICKS {
                            w.pusher = None;
                            self.swing_weight(i, true);
                            continue;
                        }
                    }
                    (Some((e, _)), _) => w.pusher = Some((*e, tick)),
                    (None, _) => w.pusher = None,
                }
            }
            let lift = &self.gates.lifts[i];
            let weight = usize::from(weighted);
            let w = &mut self.well.watch[i];
            if riders >= 1 && riders + weight >= 2 {
                let since = *w.loaded_since.get_or_insert(tick);
                if tick >= since + BOARD_TICKS {
                    let ticks = if riders >= 2 {
                        lift.ride_ticks
                    } else {
                        lift.weighted_ride_ticks
                    };
                    self.ride(i, copy, &id, dock, ticks);
                }
                continue;
            }
            w.loaded_since = None;
            // An empty cage below climbs back for the others.
            if dock == 1 && riders == 0 {
                let since = *w.empty_since.get_or_insert(tick);
                if tick >= since + RETURN_TICKS {
                    let ticks = lift.ride_ticks;
                    self.ride(i, copy, &id, dock, ticks);
                }
            } else {
                w.empty_since = None;
            }
        }
    }

    fn ride(&mut self, i: usize, copy: u8, id: &str, from: u8, ticks: u32) {
        let start = self.tick + GATE_LEAD;
        let Some(lift) = self.gates.lift_mut(copy, id) else {
            return;
        };
        lift.schedule(Ride { start, from, ticks });
        self.well.watch[i] = LiftWatch::default();
        println!(
            "[well] copy {copy}: cage {id} rides from dock {from} at tick {start} ({} s)",
            ticks / SIM_HZ
        );
        self.tell_copy(
            copy,
            &ServerMsg::Lift {
                id: id.to_owned(),
                tick: start,
                from,
                ticks,
            },
        );
    }

    fn swing_weight(&mut self, i: usize, on: bool) {
        let tick = self.tick + GATE_LEAD;
        let (copy, id) = {
            let lift = &self.gates.lifts[i];
            (lift.copy, lift.id.clone())
        };
        if let Some(lift) = self.gates.lift_mut(copy, &id) {
            lift.set_weight(tick, on);
        }
        self.well.watch[i] = LiftWatch::default();
        self.tell_copy(copy, &ServerMsg::LiftWeight { id, tick, on });
    }

    /// A player admitted into copy `copy`: its cages' rides and weights.
    pub(super) fn tell_lifts(&mut self, conn: super::ConnId, copy: u8) {
        let mut msgs = Vec::new();
        for lift in self.gates.lifts.iter().filter(|l| l.copy == copy) {
            for r in &lift.rides {
                msgs.push(ServerMsg::Lift {
                    id: lift.id.clone(),
                    tick: r.start,
                    from: r.from,
                    ticks: r.ticks,
                });
            }
            for (tick, on) in &lift.weights {
                msgs.push(ServerMsg::LiftWeight {
                    id: lift.id.clone(),
                    tick: *tick,
                    on: *on,
                });
            }
        }
        for msg in msgs {
            self.send_control(conn, &msg);
        }
    }

    fn tick_gaze(&mut self) {
        let Some(gaze) = self.well.gaze.as_ref() else {
            return;
        };
        let tick = self.tick;
        let mut caught: Vec<(Entity, u8, bool)> = Vec::new();
        for c in self.clients.values() {
            let Some(p) = self.world.get::<Player>(c.entity) else {
                continue;
            };
            if p.dead_until != 0 {
                continue;
            }
            let copy = self.copy_of(p.body.pos);
            if copy == 0 {
                continue;
            }
            // judged on the tick the body is at (its newest input's), the
            // tick its owner draws the beam at
            if p.afflictions.veiled_until > tick {
                continue;
            }
            let head = p.body.pos + Vec3::new(0.0, 1.65, 0.0);
            if gaze.sees(&self.terrain, p.last_input_tick, offset_of(copy), head) {
                caught.push((c.entity, copy, p.afflictions.marked_until > tick));
            }
        }
        for (player, copy, already) in caught {
            // a soul following them veils them from the light, once
            if !already
                && let Some(mut p) = self.world.get_mut::<Player>(player)
                && p.afflictions.take_soul(tick)
            {
                p.afflictions.veiled_until = tick + VEIL_TICKS;
                continue;
            }
            self.mark(player, copy, already);
        }
    }

    /// The Gaze's light fell on `player`: Marked for a while; the first time,
    /// the run's creatures near come for them and the chain jerks them out
    /// toward the shaft.
    fn mark(&mut self, player: Entity, copy: u8, already: bool) {
        let tick = self.tick;
        let Some(pos) = self.world.get_mut::<Player>(player).map(|mut p| {
            p.afflictions.marked_until = tick + MARK_TICKS;
            p.body.pos
        }) else {
            return;
        };
        if already {
            return;
        }
        let name = self
            .world
            .get::<Player>(player)
            .map(|p| p.sheet.name.clone())
            .unwrap_or_default();
        println!("[well] copy {copy}: the Gaze marks {name}");
        let guards: Vec<Entity> = self
            .runs
            .iter()
            .flatten()
            .filter(|r| r.copy == copy)
            .flat_map(|r| r.mobs.iter().map(|m| m.entity))
            .collect();
        for mob in guards {
            let Some(mut m) = self.world.get_mut::<super::Mob>(mob) else {
                continue;
            };
            if m.boss
                || m.mode == MobMode::Dead
                || matches!(m.mode, MobMode::Chase(_))
                || (m.pos - pos).length() > GUARD_CALL
            {
                continue;
            }
            m.mode = MobMode::Chase(player);
            m.next_think = tick;
        }
        let axis = self.well.gaze.as_ref().map_or(Vec3::ZERO, |g| {
            let c = g.spec().center;
            Vec3::new(c[0], 0.0, c[1]) + offset_of(copy)
        });
        let toward = Vec3::new(axis.x - pos.x, 0.0, axis.z - pos.z);
        let d = toward.length();
        if d > 0.5 {
            self.push_player(player, toward * (CHAIN_PULL / d), 0.0);
        }
    }
}

impl Sim {
    /// The way from `pos` to the axis of the map's shaft (its `voids`) on
    /// the level, unit length; None on a map without one, or on the axis.
    pub(super) fn toward_shaft(&self, pos: Vec3) -> Option<Vec3> {
        let offset = if self.instanced {
            offset_of(self.copy_of(pos))
        } else {
            Vec3::ZERO
        };
        self.game
            .voids
            .iter()
            .map(|v| {
                Vec3::new(
                    v.center.0 + offset.x - pos.x,
                    0.0,
                    v.center.1 + offset.z - pos.z,
                )
            })
            .min_by(|a, b| a.length_squared().total_cmp(&b.length_squared()))
            .filter(|d| d.length_squared() > 0.01)
            .map(Vec3::normalize)
    }

    // -------------------------------------------------------------- souls

    /// The souls freed in the run of the copy `pos` stands in (0 outside one).
    fn spark_at(&self, pos: Vec3) -> u16 {
        let copy = self.copy_of(pos);
        if copy == 0 {
            return 0;
        }
        self.runs
            .iter()
            .flatten()
            .find(|r| r.copy == copy)
            .map_or(0, |r| r.souls)
    }

    fn souls_def(&self, pos: Vec3) -> Option<realm_rules::dungeons::Souls> {
        let copy = self.copy_of(pos);
        let run = self.runs.iter().flatten().find(|r| r.copy == copy)?;
        self.rules()
            .dungeons
            .dungeons
            .get(&run.dungeon)?
            .souls
            .clone()
    }

    /// Despair on a player at `pos` lasts this share of itself (the Spark).
    pub(super) fn despair_share(&self, pos: Vec3) -> f32 {
        let souls = self.spark_at(pos);
        if souls == 0 {
            return 1.0;
        }
        self.souls_def(pos).map_or(1.0, |d| {
            1.0 - (d.despair_cut * f32::from(souls)).min(d.despair_cap)
        })
    }

    /// A player's blow on a run's boss at `pos` is this much stronger.
    pub(super) fn spark_on_boss(&self, pos: Vec3) -> f32 {
        let souls = self.spark_at(pos);
        if souls == 0 {
            return 1.0;
        }
        self.souls_def(pos)
            .map_or(1.0, |d| 1.0 + d.boss_damage * f32::from(souls))
    }

    /// A soul following `player` spends itself for them (a Pallid's kiss
    /// taken in their place, a Choir voice held): false when none follows.
    pub(super) fn take_soul(&mut self, player: Entity) -> bool {
        let tick = self.tick;
        self.world
            .get_mut::<Player>(player)
            .is_some_and(|mut p| p.afflictions.take_soul(tick))
    }

    /// The cells of run `i`: a player standing at a closed one long enough
    /// opens it and its soul follows them.
    pub(super) fn cells_tick(&mut self, i: usize, def: &DungeonDef) {
        let Some(souls) = def.souls.as_ref() else {
            return;
        };
        let tick = self.tick;
        let Some(copy) = self.runs[i].as_ref().map(|r| r.copy) else {
            return;
        };
        let offset = offset_of(copy);
        let players: Vec<(Entity, Vec3)> = self
            .in_copy(copy)
            .into_iter()
            .filter_map(|(e, _)| {
                let p = self.world.get::<Player>(e)?;
                (p.dead_until == 0).then_some((e, p.body.pos))
            })
            .collect();
        let open_ticks = (souls.open_s * SIM_HZ as f32) as u32;
        for c in 0..souls.cells.len() {
            let Some(r) = self.runs[i].as_mut() else {
                return;
            };
            if r.cells.get(c).is_none_or(|open| *open) {
                continue;
            }
            let at = Vec3::new(souls.cells[c][0], souls.cells[c][1], souls.cells[c][2]) + offset;
            let near = players
                .iter()
                .find(|(_, p)| planar_distance(*p, at) <= souls.reach && (p.y - at.y).abs() < 2.0);
            match (near, r.openers[c]) {
                (Some((e, _)), Some((who, since))) if *e == who => {
                    if tick >= since + open_ticks {
                        self.open_cell(i, c, *e, souls);
                    }
                }
                (Some((e, _)), _) => r.openers[c] = Some((*e, tick)),
                (None, _) => r.openers[c] = None,
            }
        }
    }

    fn open_cell(
        &mut self,
        i: usize,
        c: usize,
        opener: Entity,
        souls: &realm_rules::dungeons::Souls,
    ) {
        let tick = self.tick;
        let Some(r) = self.runs[i].as_mut() else {
            return;
        };
        r.cells[c] = true;
        r.openers[c] = None;
        r.souls += 1;
        let (freed, copy) = (r.souls, r.copy);
        let follow = (souls.follow_s * SIM_HZ as f32) as u32;
        let name = self
            .world
            .get_mut::<Player>(opener)
            .map(|mut p| {
                p.afflictions
                    .add_soul(tick, tick + follow, souls.max_follow);
                p.sheet.name.clone()
            })
            .unwrap_or_default();
        println!("[well] copy {copy}: {name} frees soul {c} ({freed} freed)");
        self.say(
            i,
            &format!("{name} frees a soul from its cell. Souls freed: {freed}."),
        );
    }

    // -------------------------------------------------------------- the Choir

    /// The Choir's step fires: its singers at their spots (rooted where they
    /// sing), a guard by each.
    pub(super) fn start_choir(&mut self, i: usize, s: usize, c: &Choir) {
        let rules = self.rules();
        let Some((party, copy)) = self.runs[i].as_ref().map(|r| (r.roster.len(), r.copy)) else {
            return;
        };
        let spots = if party <= c.solo_party {
            &c.spots_solo
        } else {
            &c.spots_group
        };
        let entry = |at: [f32; 3], mob: &str, role: &str| SpawnEntry {
            mob: mob.to_owned(),
            role: role.to_owned(),
            at,
            ..SpawnEntry::default()
        };
        let mut entries: Vec<SpawnEntry> =
            spots.iter().map(|sp| entry(*sp, &c.mob, &c.role)).collect();
        if !c.guard.is_empty() {
            for sp in spots {
                // between the singer and the shaft
                let inward = Vec3::new(-sp[0], 0.0, -sp[2]).normalize_or_zero() * 2.2;
                entries.push(entry(
                    [sp[0] + inward.x, sp[1], sp[2] + inward.z],
                    &c.guard,
                    "trash",
                ));
            }
        }
        let before = self.runs[i].as_ref().map_or(0, |r| r.mobs.len());
        self.spawn_step(i, s, &entries);
        let singers: Vec<usize> = (before..before + spots.len()).collect();
        let offset = offset_of(copy);
        let mut placed = Vec::new();
        for &k in &singers {
            let Some(entity) = self.runs[i]
                .as_ref()
                .and_then(|r| r.mobs.get(k))
                .map(|m| m.entity)
            else {
                continue;
            };
            if let Some(mut m) = self.world.get_mut::<Mob>(entity) {
                // a singer keeps to its ring
                m.move_speed = 0.0;
                placed.push(m.pos);
            }
        }
        let max = rules.dungeons.group.max_party.max(2) as f32;
        let u = ((party as f32 - 1.0) / (max - 1.0)).clamp(0.0, 1.0);
        let window = c.window_s + (c.window_full_s - c.window_s) * u;
        let spots_map: Vec<Vec3> = spots
            .iter()
            .map(|sp| Vec3::new(sp[0], sp[1], sp[2]) + offset)
            .collect();
        if let Some(r) = self.runs[i].as_mut() {
            r.choir = Some(ChoirState {
                step: s,
                singers,
                spots: if placed.len() == spots_map.len() {
                    placed
                } else {
                    spots_map
                },
                entry: entry([0.0; 3], &c.mob, &c.role),
                window: (window * SIM_HZ as f32) as u32,
                hold: (c.hold_s * SIM_HZ as f32) as u32,
                window_end: None,
                held: false,
                done: false,
            });
        }
        println!(
            "[well] copy {copy}: the Choir sings ({} singers, window {window:.0} s)",
            spots.len()
        );
    }

    fn singer_alive(&self, i: usize, k: usize) -> bool {
        self.runs[i]
            .as_ref()
            .and_then(|r| r.mobs.get(k))
            .and_then(|m| self.world.get::<Mob>(m.entity))
            .is_some_and(|m| m.mode != MobMode::Dead)
    }

    /// The Choir's window: opened by the first voice to break off, closed
    /// by the last; run out, the living raise the fallen.
    pub(super) fn choir_tick(&mut self, i: usize) {
        let tick = self.tick;
        let Some((singers, window_end, window, hold, held, copy)) =
            self.runs[i].as_ref().and_then(|r| {
                let c = r.choir.as_ref().filter(|c| !c.done)?;
                Some((
                    c.singers.clone(),
                    c.window_end,
                    c.window,
                    c.hold,
                    c.held,
                    r.copy,
                ))
            })
        else {
            return;
        };
        let fallen = singers
            .iter()
            .filter(|&&k| !self.singer_alive(i, k))
            .count();
        if fallen == singers.len() {
            if let Some(c) = self.runs[i].as_mut().and_then(|r| r.choir.as_mut()) {
                c.done = true;
            }
            println!("[well] copy {copy}: the Choir falls silent");
            self.say(i, "The Choir falls silent.");
            return;
        }
        if fallen == 0 {
            return;
        }
        match window_end {
            None => {
                // a soul following anyone in the copy holds one voice, once
                let holder = (!held)
                    .then(|| {
                        self.in_copy(copy).into_iter().find(|(e, _)| {
                            self.world
                                .get::<Player>(*e)
                                .is_some_and(|p| p.afflictions.soul_count(tick) > 0)
                        })
                    })
                    .flatten();
                let mut end = tick + window;
                let mut holding = false;
                if let Some((e, _)) = holder
                    && self.take_soul(e)
                {
                    end += hold;
                    holding = true;
                }
                if let Some(c) = self.runs[i].as_mut().and_then(|r| r.choir.as_mut()) {
                    c.window_end = Some(end);
                    c.held |= holding;
                }
                let secs = (end - tick) / SIM_HZ;
                if holding {
                    self.say(i, &format!("A voice breaks off! A freed soul holds a singer's voice: {secs} seconds to silence the rest."));
                } else {
                    self.say(i, &format!("A voice breaks off! The rest of the Choir must fall within {secs} seconds."));
                }
            }
            Some(end) if tick >= end => {
                self.raise_singers(i);
                if let Some(c) = self.runs[i].as_mut().and_then(|r| r.choir.as_mut()) {
                    c.window_end = None;
                }
                println!("[well] copy {copy}: the Choir rises again");
                self.say(i, "The Choir rises again!");
            }
            Some(_) => {}
        }
    }

    /// The fallen singers stand again at their spots, whole (counted and
    /// paid once: they keep their places in the run's list).
    fn raise_singers(&mut self, i: usize) {
        let rules = self.rules();
        let Some((singers, spots, entry, step, difficulty, party)) =
            self.runs[i].as_ref().and_then(|r| {
                let c = r.choir.as_ref()?;
                Some((
                    c.singers.clone(),
                    c.spots.clone(),
                    c.entry.clone(),
                    c.step,
                    r.difficulty,
                    r.roster.len(),
                ))
            })
        else {
            return;
        };
        let Some(pack) = self.runs[i].as_ref().and_then(|r| r.step_pack[step]) else {
            return;
        };
        let Some(species) = self.game.species.iter().position(|x| x.id == entry.mob) else {
            return;
        };
        let diff = rules.dungeons.difficulties[difficulty].clone();
        let hp_scale = rules.dungeons.hp_scale(difficulty, &entry.role, party);
        for (slot, &k) in singers.iter().enumerate() {
            if self.singer_alive(i, k) {
                continue;
            }
            let Some(level) = self.runs[i]
                .as_ref()
                .and_then(|r| r.mobs.get(k))
                .map(|m| m.level)
            else {
                continue;
            };
            let at = spots.get(slot).copied().unwrap_or_default();
            let mut e = entry.clone();
            e.at = [at.x, at.y, at.z];
            let raised =
                self.spawn_run_mob(pack, species, level, at, hp_scale, diff.damage, &e, false);
            if let Some(mut m) = self.world.get_mut::<Mob>(raised) {
                m.exp_reward = 0;
                m.windup_scale = diff.telegraph;
                m.drop_scale = 0.0;
                m.move_speed = 0.0;
            }
            if let Some(m) = self.runs[i].as_mut().and_then(|r| r.mobs.get_mut(k)) {
                m.entity = raised;
            }
        }
    }
}

impl Sim {
    // ------------------------------------------------------------- mirror

    /// Run `i`'s Warden (the creature of the mirror's step) and its step.
    fn warden_of(&self, i: usize, m: &Mirror) -> Option<Entity> {
        let rules = self.rules();
        let r = self.runs[i].as_ref()?;
        let def = rules.dungeons.dungeons.get(&r.dungeon)?;
        let step = def.steps.iter().position(|s| s.id == m.boss)?;
        r.mobs.iter().find(|x| x.step == step).map(|x| x.entity)
    }

    /// The Warden feeds (a pattern `feed` landing): health back for every
    /// soul still in its cell, while his floor stands.
    pub(super) fn feed(&mut self, mob: Entity) {
        let rules = self.rules();
        let Some(pos) = self.world.get::<Mob>(mob).map(|m| m.pos) else {
            return;
        };
        let copy = self.copy_of(pos);
        let Some(i) = self.run_index(copy) else {
            return;
        };
        let Some(r) = self.runs[i].as_ref() else {
            return;
        };
        let Some(m) = rules
            .dungeons
            .dungeons
            .get(&r.dungeon)
            .and_then(|d| d.mirror.as_ref())
        else {
            return;
        };
        // once his floor begins to give way he feeds no more
        if r.mirror.open_tick != 0 {
            return;
        }
        let closed = r.cells.iter().filter(|open| !**open).count();
        if closed == 0 {
            return;
        }
        if let Some(mut w) = self.world.get_mut::<Mob>(mob) {
            let heal = w.max_hp * m.feed_share * closed as f32;
            w.hp = (w.hp + heal).min(w.max_hp);
            println!("[well] copy {copy}: the Warden feeds on {closed} souls (+{heal:.0} hp)");
        }
    }

    /// Run `i`'s Warden: his floor gives way under him once he is low, the
    /// souls freed rise in the mirror and strike him; whole again (the party
    /// fell) he has his floor back.
    pub(super) fn mirror_tick(&mut self, i: usize, def: &DungeonDef) {
        let Some(m) = def.mirror.as_ref() else {
            return;
        };
        let Some(warden) = self.warden_of(i, m) else {
            return;
        };
        let tick = self.tick;
        let Some((copy, party, souls, state)) = self.runs[i]
            .as_ref()
            .map(|r| (r.copy, r.roster.len(), r.souls, r.mirror))
        else {
            return;
        };
        let Some((share, alive, fighting, max_hp, home)) = self.world.get::<Mob>(warden).map(|w| {
            (
                w.hp / w.max_hp.max(1.0),
                w.mode != MobMode::Dead,
                matches!(w.mode, MobMode::Chase(_)),
                w.max_hp,
                w.home,
            )
        }) else {
            return;
        };
        if !alive {
            return;
        }
        let living: Vec<(Entity, Vec3)> = self
            .in_copy(copy)
            .into_iter()
            .filter_map(|(e, _)| {
                let p = self.world.get::<Player>(e)?;
                (p.dead_until == 0).then_some((e, p.body.pos))
            })
            .collect();
        // Whole again: his floor back over the mirror, once no one living
        // stands under it, and he back over the pool.
        if state.open_tick != 0 && !fighting && share >= 0.999 {
            if living.iter().any(|(_, p)| p.y < home.y - 1.5) {
                return;
            }
            self.set_gate(i, &m.gate, false);
            if let Some(mut w) = self.world.get_mut::<Mob>(warden) {
                w.pos = w.home;
            }
            if let Some(r) = self.runs[i].as_mut() {
                r.mirror = MirrorState::default();
            }
            println!("[well] copy {copy}: the Warden is whole; his floor is back");
            return;
        }
        if state.open_tick == 0 {
            if share < m.below && fighting {
                let at = tick + (m.warn_s * SIM_HZ as f32) as u32;
                self.set_gate_at(i, &m.gate, true, at);
                if let Some(r) = self.runs[i].as_mut() {
                    r.mirror.open_tick = at.max(tick + super::dungeon::GATE_LEAD);
                }
                self.say(
                    i,
                    "The Warden shrieks and the floor of the well cracks open under you!",
                );
                println!("[well] copy {copy}: the Warden's floor gives way at tick {at}");
            }
            return;
        }
        if tick < state.open_tick {
            return;
        }
        if state.rise_tick == 0 {
            let below = if party <= m.solo_party {
                m.rise_below_solo
            } else {
                m.rise_below
            };
            if share < below {
                let every = ((m.strike_s * SIM_HZ as f32) as u32).max(1);
                if let Some(r) = self.runs[i].as_mut() {
                    r.mirror.rise_tick = tick;
                    r.mirror.next_strike = tick + every;
                }
                self.say(
                    i,
                    if souls > 0 {
                        "The souls you freed rise out of the mirror against the Warden!"
                    } else {
                        "The mirror lies still: no soul you freed is here to rise."
                    },
                );
                println!("[well] copy {copy}: {souls} souls rise against the Warden");
            }
            return;
        }
        if souls == 0 || tick < state.next_strike {
            return;
        }
        let every = ((m.strike_s * SIM_HZ as f32) as u32).max(1);
        if let Some(r) = self.runs[i].as_mut() {
            r.mirror.next_strike += every;
        }
        let Some(&(credit, _)) = living.first() else {
            return;
        };
        self.dot_mob(credit, warden, max_hp * m.strike_share * f32::from(souls));
    }

    /// The Warden's floor and the mirror as the copy's players see it.
    pub(super) fn mirror_view(&self, i: usize) -> Option<realm_proto::control::MirrorView> {
        let rules = self.rules();
        let r = self.runs[i].as_ref()?;
        let m = rules.dungeons.dungeons.get(&r.dungeon)?.mirror.as_ref()?;
        let warden = self.warden_of(i, m)?;
        Some(realm_proto::control::MirrorView {
            warden: self.net_id_of(warden),
            open_tick: r.mirror.open_tick,
            warn_ticks: (m.warn_s * SIM_HZ as f32) as u32,
            rise_tick: r.mirror.rise_tick,
            strike_ms: (m.strike_s * 1000.0) as u32,
            souls: r.souls,
        })
    }
}
