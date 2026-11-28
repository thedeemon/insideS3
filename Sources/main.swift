import WASILibc

// Unit S³ in R⁴. The last three frame vectors span the camera's tangent space.
private typealias Vector = SIMD4<Double>
private struct Frame {
    var position = Vector(0, 0, 0, 1)
    var right = Vector(1, 0, 0, 0)
    var up = Vector(0, 1, 0, 0)
    var forward = Vector(0, 0, 1, 0)
}
private enum Scene { static var camera = Frame() }

private func rotate(_ a: inout Vector, _ b: inout Vector, _ angle: Double) {
    let c = cos(angle)
    let s = sin(angle)
    let old = a
    a = c * old + s * b
    b = c * b - s * old
}

@_cdecl("camera_step")
public func cameraStep(_ keys: Int32, _ seconds: Double) {
    if keys & 4096 != 0 { Scene.camera = Frame(); return }
    let dt = min(max(seconds, 0), 0.05)
    func axis(_ bit: Int32) -> Double {
        Double(((keys >> bit) & 1) - ((keys >> (bit + 1)) & 1))
    }
    let yaw = axis(6) * dt
    if yaw != 0 {
        rotate(&Scene.camera.forward, &Scene.camera.right, yaw)
    }
    let pitch = axis(8) * dt
    if pitch != 0 {
        rotate(&Scene.camera.forward, &Scene.camera.up, pitch)
    }
    let roll = axis(10) * dt
    if roll != 0 {
        rotate(&Scene.camera.up, &Scene.camera.right, roll)
    }
    // Each translation follows a great circle and parallel-transports the frame.
    let forward = axis(0) * dt * 0.5
    if forward != 0 {
        rotate(&Scene.camera.position, &Scene.camera.forward, forward)
    }
    let strafe = axis(2) * dt * 0.5
    if strafe != 0 {
        rotate(&Scene.camera.position, &Scene.camera.right, strafe)
    }
    let lift = axis(4) * dt * 0.5
    if lift != 0 {
        rotate(&Scene.camera.position, &Scene.camera.up, lift)
    }
}

private func unit(_ v: Vector) -> Vector { v / (v * v).sum().squareRoot() }

private enum Cube {
    static let corners: [Vector] = (0..<8).map { i in
        let x = i & 1 == 0 ? -0.12 : 0.12
        let y = i & 2 == 0 ? -0.12 : 0.12
        let z = i & 4 == 0 ? -0.12 : 0.12
        return unit(Vector(x, y, 0.8*z + 0.6, 0.8 - 0.6*z))
    }
    static let indices = [
        0,2,3, 0,3,1,  4,5,7, 4,7,6,
        0,4,6, 0,6,2,  1,3,7, 1,7,5,
        0,1,5, 0,5,4,  2,6,7, 2,7,3
    ]
}

private enum Target {
    static let viewportPlanes: [Vector] = [
        Vector(420,0,320,0), Vector(-420,0,320,0),
        Vector(0,420,240,0), Vector(0,-420,240,0)
    ]
    static let width = 640, height = 480
    static let pixels = UnsafeMutablePointer<UInt32>.allocate(capacity: width * height)
    static let depth = UnsafeMutablePointer<Double>.allocate(capacity: width * height)
}

// Work in the camera's orthonormal 4D basis. Normalization and great-circle
// midpoints in this basis are identical to those in world coordinates.
private func cameraPoint(_ p: Vector, _ f: Frame) -> Vector {
    Vector((p*f.right).sum(), (p*f.up).sum(), (p*f.forward).sum(), (p*f.position).sum())
}

private struct ScreenPoint {
    let x, y, depth: Double
}

private func project(_ p: Vector) -> ScreenPoint {
    // Along any one pixel ray, w/z is proportional to cot(geodesic distance).
    // It increases toward the camera and interpolates linearly on screen.
    ScreenPoint(x: 320 + 420*p.x/p.z, y: 240 - 420*p.y/p.z, depth: p.w/p.z)
}

private func edge(_ a: ScreenPoint, _ b: ScreenPoint, _ x: Double, _ y: Double) -> Double {
    (b.x-a.x)*(y-a.y) - (b.y-a.y)*(x-a.x)
}

private func triangleColor(_ corner: Vector) -> UInt32 {
    let f = Scene.camera
    let world = corner.x*f.right + corner.y*f.up + corner.z*f.forward + corner.w*f.position
    // Quantize before hashing so roundoff from camera motion does not change the tint.
    var hash: UInt32 = 2166136261
    for i in 0..<4 {
        let coordinate = Int32((world[i] * 65536).rounded(.toNearestOrEven))
        hash = (hash ^ UInt32(bitPattern: coordinate)) &* 16777619
    }
    hash ^= hash >> 16
    // Keep all channels bright enough to stand out against the background.
    return 0xff404040 + (hash & 0x00bfbfbf)
}

private func draw(_ a: Vector, _ b: Vector, _ c: Vector) {
    // A great-circle edge stays within any homogeneous half-space containing
    // both endpoints. Reject invisible branches without changing their vertices.
    for normal in Target.viewportPlanes {
        if max((a*normal).sum(), (b*normal).sum(), (c*normal).sum()) < 0 { return }
    }

    let near = 1e-7
    guard max(a.z, b.z, c.z) >= near else { return }
    if min(a.z, b.z, c.z) >= near {
        let p = project(a), q = project(b), r = project(c)
        if abs(edge(p, q, r.x, r.y)) <= 400 {
            rasterize(p, q, r, color: triangleColor(a))
            return
        }
    } else {
        // Perspective division is singular at z=0. Measure the front portion,
        // but always subdivide the original spherical triangle.
        let front = clipped([a,b,c], normal: Vector(0,0,1,0), offset: near).map(project)
        guard front.count >= 3 else { return }
        var twiceArea = 0.0
        for i in 1..<front.count-1 {
            twiceArea += abs(edge(front[0], front[i], front[i+1].x, front[i+1].y))
        }
        if twiceArea <= 400 {
            let color = triangleColor(a)
            for i in 1..<front.count-1 {
                rasterize(front[0], front[i], front[i+1], color: color)
            }
            return
        }
    }
    let ab = unit(a+b), bc = unit(b+c), ca = unit(c+a)
    draw(a, ab, ca)
    draw(b, bc, ab)
    draw(c, ca, bc)
    draw(ab, bc, ca)
}

private func rasterize(_ p: ScreenPoint, _ q: ScreenPoint, _ r: ScreenPoint, color: UInt32) {
    let twiceArea = edge(p, q, r.x, r.y)
    guard abs(twiceArea) > 1e-12 else { return }
    // Clamp in floating point before converting very distant projections to wasm32 Int.
    let left = ceil(max(0, min(p.x,q.x,r.x) - 0.5))
    let right = floor(min(Double(Target.width-1), max(p.x,q.x,r.x) - 0.5))
    let top = ceil(max(0, min(p.y,q.y,r.y) - 0.5))
    let bottom = floor(min(Double(Target.height-1), max(p.y,q.y,r.y) - 0.5))
    guard left <= right && top <= bottom else { return }
    for y in Int(top)...Int(bottom) {
        for x in Int(left)...Int(right) {
            let sx = Double(x)+0.5, sy = Double(y)+0.5
            let u = edge(q,r,sx,sy)/twiceArea
            let v = edge(r,p,sx,sy)/twiceArea
            let w = 1-u-v
            guard min(u,v,w) >= -1e-10 else { continue }
            let depth = u*p.depth + v*q.depth + w*r.depth
            let i = y*Target.width + x
            if depth > Target.depth[i] {
                Target.depth[i] = depth
                Target.pixels[i] = color
            }
        }
    }
}

// Clip homogeneous chords before perspective division.
private func clipped(_ polygon: [Vector], normal: Vector, offset: Double = 0) -> [Vector] {
    guard var previous = polygon.last else { return [] }
    var result: [Vector] = []
    var d = (previous*normal).sum() - offset
    for current in polygon {
        let e = (current*normal).sum() - offset
        if (d < 0) != (e < 0) {
            result.append(previous + (current-previous)*(d/(d-e)))
        }
        if e >= 0 { result.append(current) }
        previous = current
        d = e
    }
    return result
}

@_cdecl("image_width")
public func imageWidth() -> Int32 { Int32(Target.width) }

@_cdecl("image_height")
public func imageHeight() -> Int32 { Int32(Target.height) }

@_cdecl("image_pixels")
public func imagePixels() -> UnsafeMutablePointer<UInt32> {
    let count = Target.width * Target.height
    Target.pixels.update(repeating: 0xff21150e, count: count)
    Target.depth.update(repeating: -.infinity, count: count)
    let vertices = Cube.corners.map { cameraPoint($0, Scene.camera) }
    for i in stride(from: 0, to: Cube.indices.count, by: 3) {
        draw(vertices[Cube.indices[i]], vertices[Cube.indices[i+1]], vertices[Cube.indices[i+2]])
    }
    return Target.pixels
}
