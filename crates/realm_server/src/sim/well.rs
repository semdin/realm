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

use bevy_ecs::prelude::*;
use realm_proto::control::ServerMsg;
use realm_sim::lifts::Ride;
use realm_sim::{SIM_HZ, Vec3};

use super::dungeon::{GATE_LEAD, offset_of};
use super::{MobMode, Player, Sim, planar_distance};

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
            let riders = bodies.iter().filter(|(_, p)| lift.inside(now, *p)).count();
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
            let head = p.body.pos + Vec3::new(0.0, 1.65, 0.0);
            if gaze.sees(&self.terrain, p.last_input_tick, offset_of(copy), head) {
                caught.push((c.entity, copy, p.afflictions.marked_until > tick));
            }
        }
        for (player, copy, already) in caught {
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
