use spacetimedb::SpacetimeType;
use serde::{Deserialize, Serialize};

#[derive(SpacetimeType, Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Vec3 {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

impl Vec3 {
    pub const ZERO: Vec3 = Vec3 { x: 0.0, y: 0.0, z: 0.0 };

    pub fn new(x: f32, y: f32, z: f32) -> Self {
        Self { x, y, z }
    }

    pub fn distance_sq(&self, other: &Vec3) -> f32 {
        let dx = self.x - other.x;
        let dy = self.y - other.y;
        let dz = self.z - other.z;
        dx * dx + dy * dy + dz * dz
    }

    pub fn distance(&self, other: &Vec3) -> f32 {
        self.distance_sq(other).sqrt()
    }

    pub fn distance_2d_sq(&self, other: &Vec3) -> f32 {
        let dx = self.x - other.x;
        let dz = self.z - other.z;
        dx * dx + dz * dz
    }

    pub fn distance_2d(&self, other: &Vec3) -> f32 {
        self.distance_2d_sq(other).sqrt()
    }

    pub fn length(&self) -> f32 {
        (self.x * self.x + self.y * self.y + self.z * self.z).sqrt()
    }

    pub fn normalized(&self) -> Vec3 {
        let l = self.length();
        if l > 0.0001 {
            Vec3 {
                x: self.x / l,
                y: self.y / l,
                z: self.z / l,
            }
        } else {
            Vec3::ZERO
        }
    }

    pub fn direction_to(&self, target: &Vec3) -> Vec3 {
        Vec3 {
            x: target.x - self.x,
            y: target.y - self.y,
            z: target.z - self.z,
        }
        .normalized()
    }

    pub fn move_toward(&self, target: &Vec3, max_delta: f32) -> Vec3 {
        let d = self.distance(target);
        if d <= max_delta || d < 0.0001 {
            *target
        } else {
            let dir = self.direction_to(target);
            Vec3 {
                x: self.x + dir.x * max_delta,
                y: self.y + dir.y * max_delta,
                z: self.z + dir.z * max_delta,
            }
        }
    }

    pub fn dot(&self, other: &Vec3) -> f32 {
        self.x * other.x + self.y * other.y + self.z * other.z
    }

    /// Checks if target is inside an FOV cone defined by forward vector, angle in degrees, and max range.
    pub fn is_in_cone(&self, forward: &Vec3, target: &Vec3, angle_deg: f32, max_dist: f32) -> bool {
        let dist = self.distance_2d(target);
        if dist > max_dist {
            return false;
        }

        let dir = Vec3 {
            x: target.x - self.x,
            y: 0.0,
            z: target.z - self.z,
        }
        .normalized();

        let fwd_norm = forward.normalized();
        let dot = fwd_norm.dot(&dir);
        let cos_half_angle = ((angle_deg * 0.5).to_radians()).cos();

        dot >= cos_half_angle
    }

    /// Calculates yaw rotation angle in radians around the Y axis.
    pub fn yaw_to(&self, target: &Vec3) -> f32 {
        let dx = target.x - self.x;
        let dz = target.z - self.z;
        (-dx).atan2(-dz)
    }
}

