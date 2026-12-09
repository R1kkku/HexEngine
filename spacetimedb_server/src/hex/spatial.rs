//! Math on the HOST's `crate::Vector3` (pub f32 x, y, z; SpacetimeType + Copy). The engine reuses the host's type
//! so a module never has two schema types named Vector3 (the Godot SDK maps a struct named Vector3 to a native
//! Vector3). Methods carry an `h_` prefix so they can't collide with the host's own inherent methods.
pub use crate::Vector3 as Vec3;

pub fn vec3(x: f32, y: f32, z: f32) -> Vec3 {
    Vec3 { x, y, z }
}

/// Horizontal unit vector from a yaw (yaw 0 looks down -Z, Godot's forward; inverse of `h_yaw_to`).
pub fn from_yaw(yaw: f32) -> Vec3 {
    vec3(-yaw.sin(), 0.0, -yaw.cos())
}

pub trait HexVec {
    fn h_finite(&self) -> bool;
    fn h_dist(&self, o: &Vec3) -> f32;
    fn h_yaw_to(&self, target: &Vec3) -> f32;
    fn h_step(&self, target: &Vec3, max_delta: f32) -> Vec3;
    fn h_in_cone(&self, forward: &Vec3, target: &Vec3, angle_deg: f32, max_dist: f32) -> bool;
}

impl HexVec for Vec3 {
    fn h_finite(&self) -> bool {
        self.x.is_finite() && self.y.is_finite() && self.z.is_finite()
    }

    /// horizontal distance
    fn h_dist(&self, o: &Vec3) -> f32 {
        ((self.x - o.x).powi(2) + (self.z - o.z).powi(2)).sqrt()
    }

    /// Godot rotation.y that looks from self to target
    fn h_yaw_to(&self, t: &Vec3) -> f32 {
        (-(t.x - self.x)).atan2(-(t.z - self.z))
    }

    /// Moves horizontally toward `target` by at most `max_delta`, keeping this point's height.
    fn h_step(&self, t: &Vec3, max_delta: f32) -> Vec3 {
        let (dx, dz) = (t.x - self.x, t.z - self.z);
        let d = (dx * dx + dz * dz).sqrt();
        if d <= max_delta || d < 1e-4 {
            return vec3(t.x, self.y, t.z);
        }
        vec3(self.x + dx / d * max_delta, self.y, self.z + dz / d * max_delta)
    }

    /// target within max_dist and inside the horizontal cone of `angle_deg` around `forward`
    fn h_in_cone(&self, forward: &Vec3, t: &Vec3, angle_deg: f32, max_dist: f32) -> bool {
        let d = self.h_dist(t);
        if d > max_dist {
            return false;
        }
        if d < 1e-4 {
            return true;
        }
        let fl = (forward.x * forward.x + forward.z * forward.z).sqrt().max(1e-6);
        let cos = ((t.x - self.x) * forward.x + (t.z - self.z) * forward.z) / (d * fl);
        cos >= (angle_deg.to_radians() * 0.5).cos()
    }
}
