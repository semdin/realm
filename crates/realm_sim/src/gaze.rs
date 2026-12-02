//! The Gaze (the Morhal Well): a pale lantern hung on a chain over the
//! shaft, sweeping the galleries with its light. It hangs at one gallery's
//! height while its beam turns once round the shaft, sinks to the next, and
//! after the lowest rises back to the top, round and round. Nothing changes
//! that, so its pose is a pure function of the tick: the server judges who
//! the light falls on and every client draws the same beam on the same tick.
//!
//! The beam is a cone from the lantern toward a point `aim_radius` out from
//! the axis and `aim_drop` below the lantern's gallery; what stands in it
//! with nothing solid between is caught.

use serde::Deserialize;

use crate::world::World;
use crate::{SIM_HZ, Vec3};

/// The Gaze as the map catalog (`maps.json` map `gaze`) describes it.
#[derive(Clone, Debug, Deserialize)]
pub struct GazeSpec {
    /// The shaft's axis on the ground plane, copy-local [x, z].
    pub center: [f32; 2],
    /// The lantern's heights in turn (copy-local), top first.
    pub levels: Vec<f32>,
    /// The beam's aim: this far out from the axis, this far below the level.
    pub aim_radius: f32,
    pub aim_drop: f32,
    /// One turn of the beam, the sink to the next level, the climb back.
    pub turn_s: f32,
    pub move_s: f32,
    pub return_s: f32,
    /// The cone's half angle (degrees) and how far the light carries.
    pub half_angle: f32,
    pub reach: f32,
}

/// The Gaze of one map (every copy hangs its own at the copy's offset).
#[derive(Clone, Debug)]
pub struct Gaze {
    spec: GazeSpec,
    turn: f64,
    moving: f64,
    back: f64,
    cos_half: f32,
}

impl Gaze {
    #[must_use]
    pub fn new(spec: GazeSpec) -> Self {
        let hz = f64::from(SIM_HZ);
        Self {
            turn: (f64::from(spec.turn_s) * hz).max(1.0),
            moving: (f64::from(spec.move_s) * hz).max(1.0),
            back: (f64::from(spec.return_s) * hz).max(1.0),
            cos_half: libm::cosf(spec.half_angle.to_radians()),
            spec,
        }
    }

    #[must_use]
    pub fn spec(&self) -> &GazeSpec {
        &self.spec
    }

    fn cycle(&self) -> f64 {
        let n = self.spec.levels.len().max(1) as f64;
        n * self.turn + (n - 1.0) * self.moving + self.back
    }

    /// The lantern's height (copy-local) at `tick`.
    fn height_at(&self, tick: f64) -> f32 {
        let levels = &self.spec.levels;
        let Some(&first) = levels.first() else {
            return 0.0;
        };
        let mut t = tick.rem_euclid(self.cycle());
        let ease = |u: f64| {
            let u = u.clamp(0.0, 1.0) as f32;
            u * u * (3.0 - 2.0 * u)
        };
        for (i, &level) in levels.iter().enumerate() {
            if t < self.turn {
                return level;
            }
            t -= self.turn;
            match levels.get(i + 1) {
                Some(&next) => {
                    if t < self.moving {
                        return level + (next - level) * ease(t / self.moving);
                    }
                    t -= self.moving;
                }
                None => return level + (first - level) * ease(t / self.back),
            }
        }
        first
    }

    /// The level whose gallery the beam sweeps at a lantern height `y`: the
    /// nearest one.
    fn level_near(&self, y: f32) -> f32 {
        self.spec
            .levels
            .iter()
            .copied()
            .min_by(|a, b| (a - y).abs().total_cmp(&(b - y).abs()))
            .unwrap_or(y)
    }

    /// The lantern (copy-local) and the beam's unit direction at `tick`
    /// (fractional for drawing). The beam turns at one steady rate.
    #[must_use]
    pub fn pose_at(&self, tick: f64) -> (Vec3, Vec3) {
        let y = self.height_at(tick);
        let eye = Vec3::new(self.spec.center[0], y, self.spec.center[1]);
        let turns = (tick / self.turn).rem_euclid(1.0) as f32;
        let yaw = turns * core::f32::consts::TAU;
        let aim = Vec3::new(
            self.spec.center[0] + self.spec.aim_radius * libm::sinf(yaw),
            self.level_near(y) - self.spec.aim_drop,
            self.spec.center[1] + self.spec.aim_radius * libm::cosf(yaw),
        );
        let dir = aim - eye;
        let len = dir.length().max(1.0e-4);
        (eye, dir / len)
    }

    /// Whether the light falls on `target` (map space; the copy stands at
    /// `offset`) at `tick`: inside the cone, within reach, nothing solid
    /// between.
    #[must_use]
    pub fn sees(&self, world: &World, tick: u32, offset: Vec3, target: Vec3) -> bool {
        let (eye, dir) = self.pose_at(f64::from(tick));
        let eye = eye + offset;
        let to = target - eye;
        let d = to.length();
        if d < 0.5 || d > self.spec.reach || to.dot(dir) < self.cos_half * d {
            return false;
        }
        // stop just short of the body: the line may graze the floor it
        // stands on
        let end = eye + to * ((d - 0.4) / d);
        world.line_hit(eye, end).is_none()
    }
}
