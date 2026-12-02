//! Cage lifts (the Morhal Well): an iron cage hung on chains in a shaft,
//! docked flush with one of two floors. It rides only with weight in it (the
//! server decides that and schedules every ride a moment ahead, as it does a
//! gate), so a cage's height is a pure function of its rides and the tick:
//! the server and the owner's prediction carry a body in it on the same
//! input tick. While a cage rides its door is shut; a floor's landing gate
//! (across the gap in the parapet the cage docks at) is shut whenever the
//! cage is not docked there.
//!
//! Cage space: x across, y up from the floor's top, +z out of the shaft
//! toward the door and the gallery (the spec's yaw turns +z into the map).

use parry3d::math::{Pose, Rot3};
use parry3d::shape::SharedShape;
use serde::Deserialize;

use crate::movement::Body;
use crate::{SIM_HZ, Vec3};

/// One cage as the map catalog (`maps.json` map `lifts`) describes it.
#[derive(Clone, Debug, Deserialize)]
pub struct LiftSpec {
    pub id: String,
    /// The cage floor's centre on the ground plane, copy-local [x, z].
    pub center: [f32; 2],
    /// Degrees about +Y: where the cage's door looks (out of the shaft).
    pub yaw: f32,
    /// The floors it docks at: [upper, lower] heights, copy-local.
    pub floors: [f32; 2],
    /// Half the cage's inner width (it is square).
    #[serde(default = "default_half")]
    pub half: f32,
    /// A ride's length with two riders, and with one and the counterweight.
    pub ride_s: f32,
    pub weighted_ride_s: f32,
    /// The counterweight's hook on the upper floor (copy-local), if it has one.
    #[serde(default)]
    pub counterweight: Option<[f32; 3]>,
}

fn default_half() -> f32 {
    1.3
}

/// A ride: leaves dock `from` (0 upper, 1 lower) at `start`, `ticks` long.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Ride {
    pub start: u32,
    pub from: u8,
    pub ticks: u32,
}

/// Bars and gates are this thick (half).
const BAR: f32 = 0.06;
/// The cage's walls stand this high (no jump clears them).
const WALL_H: f32 = 2.7;
/// A rider stands this far inside the bars.
const RIDER_MARGIN: f32 = 0.35;
/// Changes kept per lift (older ones are long past).
const KEEP: usize = 6;

/// One cage of one copy.
#[derive(Clone, Debug)]
pub struct Lift {
    pub id: String,
    /// The copy it belongs to (0 on a client: its own).
    pub copy: u8,
    /// Map space: the cage floor's centre at the upper dock.
    origin: Vec3,
    yaw: f32,
    /// Map space heights of the two docks.
    floors: [f32; 2],
    half: f32,
    pub ride_ticks: u32,
    pub weighted_ride_ticks: u32,
    /// Map space, when it has one.
    pub counterweight: Option<Vec3>,
    /// Rides, oldest first; docked at the upper floor before the first.
    pub rides: Vec<Ride>,
    /// (tick, in the cage) counterweight changes, oldest first; on its hook
    /// before the first.
    pub weights: Vec<(u32, bool)>,
}

fn ticks(s: f32) -> u32 {
    (s * SIM_HZ as f32).round().max(1.0) as u32
}

/// Rotates `v` about +Y by `yaw` (+Z turns toward +X).
fn rot_y(v: Vec3, yaw: f32) -> Vec3 {
    let (s, c) = (libm::sinf(yaw), libm::cosf(yaw));
    Vec3::new(v.x * c + v.z * s, v.y, -v.x * s + v.z * c)
}

fn quat_y(yaw: f32) -> Rot3 {
    Rot3::from_xyzw(0.0, libm::sinf(yaw * 0.5), 0.0, libm::cosf(yaw * 0.5))
}

/// A box in cage space: half extents and centre.
struct Part {
    half: Vec3,
    at: Vec3,
}

impl Lift {
    /// `spec` placed in copy `copy` standing at `offset`.
    #[must_use]
    pub fn new(spec: &LiftSpec, copy: u8, offset: Vec3) -> Self {
        Self {
            id: spec.id.clone(),
            copy,
            origin: Vec3::new(spec.center[0], spec.floors[0], spec.center[1]) + offset,
            yaw: spec.yaw.to_radians(),
            floors: [spec.floors[0] + offset.y, spec.floors[1] + offset.y],
            half: spec.half,
            ride_ticks: ticks(spec.ride_s),
            weighted_ride_ticks: ticks(spec.weighted_ride_s),
            counterweight: spec
                .counterweight
                .map(|c| Vec3::new(c[0], c[1], c[2]) + offset),
            rides: Vec::new(),
            weights: Vec::new(),
        }
    }

    #[must_use]
    pub fn yaw(&self) -> f32 {
        self.yaw
    }

    #[must_use]
    pub fn half(&self) -> f32 {
        self.half
    }

    #[must_use]
    pub fn floors(&self) -> [f32; 2] {
        self.floors
    }

    /// The ride under way or last made at `tick` (fractional for drawing).
    fn ride_at(&self, tick: f64) -> Option<&Ride> {
        self.rides.iter().rev().find(|r| f64::from(r.start) <= tick)
    }

    /// The dock the cage stands at, None while it rides.
    #[must_use]
    pub fn docked_at(&self, tick: u32) -> Option<u8> {
        match self.ride_at(f64::from(tick)) {
            None => Some(0),
            Some(r) if tick >= r.start + r.ticks => Some(1 - r.from),
            Some(_) => None,
        }
    }

    /// The tick the newest scheduled ride ends (0: none).
    #[must_use]
    pub fn busy_until(&self) -> u32 {
        self.rides.last().map_or(0, |r| r.start + r.ticks)
    }

    /// Whether the counterweight hangs in the cage at `tick`.
    #[must_use]
    pub fn weighted(&self, tick: u32) -> bool {
        self.weights
            .iter()
            .rev()
            .find(|(t, _)| *t <= tick)
            .is_some_and(|(_, on)| *on)
    }

    /// The cage floor's height at `tick` (fractional for drawing): eased
    /// out of one dock and into the other.
    #[must_use]
    pub fn height_at(&self, tick: f64) -> f32 {
        let Some(r) = self.ride_at(tick) else {
            return self.floors[0];
        };
        let from = self.floors[usize::from(r.from.min(1))];
        let to = self.floors[usize::from(1 - r.from.min(1))];
        let u = ((tick - f64::from(r.start)) / f64::from(r.ticks.max(1))).clamp(0.0, 1.0) as f32;
        let eased = u * u * u * (u * (u * 6.0 - 15.0) + 10.0);
        from + (to - from) * eased
    }

    /// The cage floor's centre in map space at `tick`.
    #[must_use]
    pub fn floor_at(&self, tick: f64) -> Vec3 {
        Vec3::new(self.origin.x, self.height_at(tick), self.origin.z)
    }

    fn cage_space(&self, tick: f64, p: Vec3) -> Vec3 {
        rot_y(p - self.floor_at(tick), -self.yaw)
    }

    /// Whether a map point stands inside the cage at `tick` (a rider).
    #[must_use]
    pub fn inside(&self, tick: f64, p: Vec3) -> bool {
        let l = self.cage_space(tick, p);
        l.x.abs() < self.half && l.z.abs() < self.half && l.y > -0.6 && l.y < 2.2
    }

    /// Carries a body standing in the cage from `tick - 1` to `tick`: kept at
    /// the same place in the cage, inside the bars, on its floor.
    pub fn carry(&self, body: &mut Body, tick: u32) {
        if tick == 0 {
            return;
        }
        let before = f64::from(tick - 1);
        let (h0, h1) = (self.height_at(before), self.height_at(f64::from(tick)));
        if h0 == h1 || !self.inside(before, body.pos) {
            return;
        }
        let mut l = self.cage_space(before, body.pos);
        let edge = self.half - RIDER_MARGIN;
        l.x = l.x.clamp(-edge, edge);
        l.z = l.z.clamp(-edge, edge);
        l.y = l.y.clamp(0.02, 2.0);
        body.pos = self.floor_at(f64::from(tick)) + rot_y(l, self.yaw);
        if body.vel.y < 0.0 {
            body.vel.y = 0.0;
        }
    }

    /// The cage's boxes in cage space: floor, back and sides, then the door.
    fn cage_parts(&self) -> [Part; 5] {
        let (h, wh) = (self.half, WALL_H * 0.5);
        [
            Part {
                half: Vec3::new(h + BAR, 0.15, h + BAR),
                at: Vec3::new(0.0, -0.15, 0.0),
            },
            Part {
                half: Vec3::new(h + BAR, wh, BAR),
                at: Vec3::new(0.0, wh, -h - BAR),
            },
            Part {
                half: Vec3::new(BAR, wh, h + BAR),
                at: Vec3::new(-h - BAR, wh, 0.0),
            },
            Part {
                half: Vec3::new(BAR, wh, h + BAR),
                at: Vec3::new(h + BAR, wh, 0.0),
            },
            Part {
                half: Vec3::new(h + BAR, wh, BAR),
                at: Vec3::new(0.0, wh, h + BAR),
            },
        ]
    }

    /// Every collider of this cage solid at `tick`: its floor and bars, its
    /// door while it rides, each landing gate while it is not docked there.
    pub fn solid_at(&self, tick: f64, out: &mut Vec<(Pose, SharedShape)>) {
        let docked = self.docked_at(tick.floor() as u32);
        let floor = self.floor_at(tick);
        let rot = quat_y(self.yaw);
        let parts = self.cage_parts();
        let shut = if docked.is_some() { 4 } else { 5 };
        for part in &parts[..shut] {
            out.push((
                Pose::from_parts(floor + rot_y(part.at, self.yaw), rot),
                SharedShape::cuboid(part.half.x, part.half.y, part.half.z),
            ));
        }
        // the landing gates, across the parapet's gap just outside the door
        for (dock, height) in self.floors.iter().enumerate() {
            if docked == Some(dock as u8) {
                continue;
            }
            let at = Vec3::new(self.origin.x, *height, self.origin.z)
                + rot_y(Vec3::new(0.0, 0.9, self.half + 0.3), self.yaw);
            out.push((
                Pose::from_parts(at, rot),
                SharedShape::cuboid(self.half + 0.1, 0.9, 0.08),
            ));
        }
    }

    /// A ride from the dock it stands at, from `tick` on.
    pub fn schedule(&mut self, ride: Ride) {
        self.rides.retain(|r| r.start < ride.start);
        self.rides.push(ride);
        if self.rides.len() > KEEP {
            self.rides.remove(0);
        }
    }

    /// The counterweight swung into the cage (or back on its hook) at `tick`.
    pub fn set_weight(&mut self, tick: u32, on: bool) {
        self.weights.retain(|(t, _)| *t < tick);
        self.weights.push((tick, on));
        if self.weights.len() > KEEP {
            self.weights.remove(0);
        }
    }

    /// Forgets every ride (a copy reused): docked above, weight on its hook.
    pub fn reset(&mut self) {
        self.rides.clear();
        self.weights.clear();
    }
}
