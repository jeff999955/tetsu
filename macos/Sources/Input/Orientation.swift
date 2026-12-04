// Motion tracking for controllers with a gyro and an accelerometer.
//
// A Swift port of lib/src/orientation.c (Madgwick's IMU algorithm). The CChiaki module does
// not include chiaki/orientation.h, and Input must not edit macos/Bridge, so the functions
// are ported here. The values and the steps are the same as in the C file.

import Foundation
import CChiaki

extension Input {
	/// `ChiakiAccelNewZero`: the accelerometer value that counts as "at rest".
	struct AccelNewZero: Equatable {
		var x: Float = 0
		var y: Float = 0
		var z: Float = 0

		/// `chiaki_accel_new_zero_set_inactive`.
		mutating func setInactive(realAccel: Bool) {
			x = 0
			y = realAccel ? 1 : 0
			z = 0
		}

		/// `chiaki_accel_new_zero_set_active`.
		mutating func setActive(x: Float, y: Float, z: Float, realAccel: Bool) {
			self.x = x
			self.y = realAccel ? y : y - 1
			self.z = z
		}
	}

	/// `ChiakiOrientationTracker` with its functions.
	struct OrientationTracker {
		private static let sin1_4Pi: Float = 0.7071067811865475
		private static let sinNeg1_4Pi: Float = -0.7071067811865475
		private static let cos1_4Pi: Float = 0.7071067811865476
		private static let cosNeg1_4Pi: Float = 0.7071067811865476
		private static let warmupSamples: UInt64 = 30
		private static let betaWarmup: Float = 20
		private static let betaDefault: Float = 0.05
		private static let orientFuzz: Float = 0.0007
		private static let fuzzPrevWeight: Float = 0.75
		private static let fuzzPrevWeight2x: Float = 0.6

		var gyroX: Float = 0, gyroY: Float = 0, gyroZ: Float = 0
		var accelX: Float = 0, accelY: Float = 1, accelZ: Float = 0
		/// Quaternion (x, y, z, w).
		var orientX: Float = OrientationTracker.sin1_4Pi
		var orientY: Float = 0
		var orientZ: Float = 0
		var orientW: Float = OrientationTracker.cos1_4Pi
		var timestamp: UInt32 = 0
		var sampleIndex: UInt64 = 0

		/// `chiaki_orientation_tracker_init`.
		init() {}

		/// `chiaki_orientation_tracker_update`.
		mutating func update(gx: Float, gy: Float, gz: Float, ax: Float, ay: Float, az: Float,
			accelZero: AccelNewZero, accelZeroApplied: Bool, timestampUs: UInt32) {
			var ax = ax, ay = ay, az = az
			gyroX = gx
			gyroY = gy
			gyroZ = gz
			if !accelZeroApplied {
				ax -= accelZero.x
				ay -= accelZero.y
				az -= accelZero.z
			}
			accelX = ax
			accelY = ay
			accelZ = az
			sampleIndex += 1
			if sampleIndex <= 1 {
				timestamp = timestampUs
				return
			}
			var deltaUs = UInt64(timestampUs)
			if deltaUs < UInt64(timestamp) {
				deltaUs += 1 << 32
			}
			deltaUs -= UInt64(timestamp)
			timestamp = timestampUs
			updateOrientation(gx: gx, gy: gy, gz: gz, ax: ax, ay: ay, az: az,
				beta: sampleIndex < Self.warmupSamples ? Self.betaWarmup : Self.betaDefault,
				timeStep: Float(deltaUs) / 1_000_000)
		}

		/// `chiaki_orientation_tracker_apply_to_controller_state`.
		func apply(to state: inout ChiakiControllerState) {
			state.gyro_x = gyroX
			state.gyro_y = gyroY
			state.gyro_z = gyroZ
			state.accel_x = accelX
			state.accel_y = accelY
			state.accel_z = accelZ
			// -90 deg rotation around x from Madgwick
			state.orient_w = Self.cosNeg1_4Pi * orientW - Self.sinNeg1_4Pi * orientX
			state.orient_x = Self.cosNeg1_4Pi * orientX + Self.sinNeg1_4Pi * orientW
			state.orient_y = Self.cosNeg1_4Pi * orientY - Self.sinNeg1_4Pi * orientZ
			state.orient_z = Self.cosNeg1_4Pi * orientZ + Self.sinNeg1_4Pi * orientY
		}

		/// `chiaki_orientation_update`.
		private mutating func updateOrientation(gx: Float, gy: Float, gz: Float, ax: Float, ay: Float, az: Float,
			beta: Float, timeStep: Float) {
			var q0 = orientW, q1 = orientX, q2 = orientY, q3 = orientZ
			var ax = ax, ay = ay, az = az

			// Rate of change of quaternion from gyroscope
			var qDot1 = 0.5 * (-q1 * gx - q2 * gy - q3 * gz)
			var qDot2 = 0.5 * (q0 * gx + q2 * gz - q3 * gy)
			var qDot3 = 0.5 * (q0 * gy - q1 * gz + q3 * gx)
			var qDot4 = 0.5 * (q0 * gz + q1 * gy - q2 * gx)

			// Feedback only if the accelerometer measurement is valid
			if !(ax == 0 && ay == 0 && az == 0) {
				var recipNorm = 1 / (ax * ax + ay * ay + az * az).squareRoot()
				ax *= recipNorm
				ay *= recipNorm
				az *= recipNorm

				let _2q0 = 2 * q0, _2q1 = 2 * q1, _2q2 = 2 * q2, _2q3 = 2 * q3
				let _4q0 = 4 * q0, _4q1 = 4 * q1, _4q2 = 4 * q2
				let _8q1 = 8 * q1, _8q2 = 8 * q2
				let q0q0 = q0 * q0, q1q1 = q1 * q1, q2q2 = q2 * q2, q3q3 = q3 * q3

				// Gradient descent corrective step
				var s0 = _4q0 * q2q2 + _2q2 * ax + _4q0 * q1q1 - _2q1 * ay
				var s1 = _4q1 * q3q3 - _2q3 * ax + 4 * q0q0 * q1 - _2q0 * ay - _4q1 + _8q1 * q1q1 + _8q1 * q2q2 + _4q1 * az
				var s2 = 4 * q0q0 * q2 + _2q0 * ax + _4q2 * q3q3 - _2q3 * ay - _4q2 + _8q2 * q1q1 + _8q2 * q2q2 + _4q2 * az
				var s3 = 4 * q1q1 * q3 - _2q1 * ax + 4 * q2q2 * q3 - _2q2 * ay
				recipNorm = s0 * s0 + s1 * s1 + s2 * s2 + s3 * s3
				// avoid NaN when the orientation is already perfect or inverse to perfect
				if recipNorm > 0.000001 {
					recipNorm = 1 / recipNorm.squareRoot()
					s0 *= recipNorm
					s1 *= recipNorm
					s2 *= recipNorm
					s3 *= recipNorm
					qDot1 -= beta * s0
					qDot2 -= beta * s1
					qDot3 -= beta * s2
					qDot4 -= beta * s3
				}
			}

			// Integrate rate of change of quaternion
			q0 += qDot1 * timeStep
			q1 += qDot2 * timeStep
			q2 += qDot3 * timeStep
			q3 += qDot4 * timeStep

			let recipNorm = 1 / (q0 * q0 + q1 * q1 + q2 * q2 + q3 * q3).squareRoot()
			q0 *= recipNorm
			q1 *= recipNorm
			q2 *= recipNorm
			q3 *= recipNorm

			Self.fuzz(q0, &orientW)
			Self.fuzz(q1, &orientX)
			Self.fuzz(q2, &orientY)
			Self.fuzz(q3, &orientZ)
		}

		/// Input fuzz filter like the one of the kernel input system.
		private static func fuzz(_ cur: Float, _ prev: inout Float) {
			let fuzz = orientFuzz
			if cur < prev + fuzz / 2 && cur > prev - fuzz / 2 {
				return
			}
			if cur < prev + fuzz && cur > prev - fuzz {
				prev = fuzzPrevWeight * prev + (1 - fuzzPrevWeight) * cur
				return
			}
			if cur < prev + fuzz * 2 && cur > prev - fuzz * 2 {
				prev = fuzzPrevWeight2x * prev + (1 - fuzzPrevWeight2x) * cur
				return
			}
			prev = cur
		}
	}
}
