//! Dungeon gates: portcullises a run opens and closes. The server schedules
//! every change a moment ahead (a server tick) and tells the run's players
//! at once, so a client's prediction moves through, or stops at, a gate on
//! the same input tick as the server does. Closed gates are the world's
//! moving colliders (a dungeon map has no staircases), with the copy's cage
//! lifts (lifts.rs), scheduled the same way.

use parry3d::math::Pose;
use parry3d::shape::SharedShape;

use crate::lifts::Lift;
use crate::movement::Body;
use crate::world::World;

/// One gate of one copy of a dungeon.
#[derive(Clone)]
pub struct Gate {
    pub id: String,
    /// The copy it belongs to (0 on a client: its own).
    pub copy: u8,
    pub pose: Pose,
    pub shape: SharedShape,
    /// (tick, open) changes, oldest first; closed before the first.
    pub changes: Vec<(u32, bool)>,
}

impl Gate {
    #[must_use]
    pub fn open_at(&self, tick: u32) -> bool {
        self.changes
            .iter()
            .rev()
            .find(|(t, _)| *t <= tick)
            .is_some_and(|(_, open)| *open)
    }
}

/// How the moving colliders stood when last applied: which gates were
/// closed, each lift's height (bits) and whether it was docked.
type Applied = (Vec<bool>, Vec<(u32, bool)>);

/// The gates and lifts of a map, and how they stood when last applied.
#[derive(Clone, Default)]
pub struct Gates {
    pub gates: Vec<Gate>,
    pub lifts: Vec<Lift>,
    applied: Option<Applied>,
}

/// Changes kept per gate (older ones are long past).
const KEEP: usize = 6;

impl Gates {
    #[must_use]
    pub fn new(gates: Vec<Gate>) -> Self {
        Self {
            gates,
            lifts: Vec::new(),
            applied: None,
        }
    }

    /// The copies' lifts join the gates (built from the map's lift specs).
    pub fn add_lifts(&mut self, lifts: Vec<Lift>) {
        self.lifts.extend(lifts);
        self.applied = None;
    }

    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.gates.is_empty() && self.lifts.is_empty()
    }

    /// Lift `id` of `copy`, to schedule a ride or a counterweight on.
    pub fn lift_mut(&mut self, copy: u8, id: &str) -> Option<&mut Lift> {
        self.applied = None;
        self.lifts.iter_mut().find(|l| l.copy == copy && l.id == id)
    }

    /// Carries a body standing in a riding cage from `tick - 1` to `tick`.
    pub fn carry(&self, body: &mut Body, tick: u32) {
        for lift in &self.lifts {
            lift.carry(body, tick);
        }
    }

    /// Opens (or closes) gate `id` of `copy` from `tick` on. Returns
    /// whether such a gate exists.
    pub fn schedule(&mut self, copy: u8, id: &str, tick: u32, open: bool) -> bool {
        let Some(g) = self.gates.iter_mut().find(|g| g.copy == copy && g.id == id) else {
            return false;
        };
        g.changes.retain(|(t, _)| *t < tick);
        g.changes.push((tick, open));
        if g.changes.len() > KEEP {
            g.changes.remove(0);
        }
        self.applied = None;
        true
    }

    /// Every gate of `copy` closed again, its cages docked above (a copy
    /// reused).
    pub fn reset(&mut self, copy: u8) {
        for g in self.gates.iter_mut().filter(|g| g.copy == copy) {
            g.changes.clear();
        }
        for l in self.lifts.iter_mut().filter(|l| l.copy == copy) {
            l.reset();
        }
        self.applied = None;
    }

    /// The ground footprints (min x, min z, max x, max z) of the gates
    /// closed at `tick`, for creatures (they walk the navigation mesh, which
    /// does not know gates).
    #[must_use]
    pub fn closed_footprints(&self, tick: u32) -> Vec<[f32; 4]> {
        self.gates
            .iter()
            .filter(|g| !g.open_at(tick))
            .map(|g| {
                let b = g.shape.compute_aabb(&g.pose);
                [b.mins.x, b.mins.z, b.maxs.x, b.maxs.z]
            })
            .collect()
    }

    /// Makes the world's moving colliders the gates closed at `tick` and
    /// the lifts as they stand then.
    pub fn apply(&mut self, world: &mut World, tick: u32) {
        let closed: Vec<bool> = self.gates.iter().map(|g| !g.open_at(tick)).collect();
        let lifts: Vec<(u32, bool)> = self
            .lifts
            .iter()
            .map(|l| {
                (
                    l.height_at(f64::from(tick)).to_bits(),
                    l.docked_at(tick).is_some(),
                )
            })
            .collect();
        if self
            .applied
            .as_ref()
            .is_some_and(|(c, l)| *c == closed && *l == lifts)
        {
            return;
        }
        let mut colliders: Vec<(Pose, SharedShape)> = self
            .gates
            .iter()
            .zip(&closed)
            .filter(|(_, c)| **c)
            .map(|(g, _)| (g.pose, g.shape.clone()))
            .collect();
        for lift in &self.lifts {
            lift.solid_at(f64::from(tick), &mut colliders);
        }
        world.set_moving(&colliders);
        self.applied = Some((closed, lifts));
    }
}
