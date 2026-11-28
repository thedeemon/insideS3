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
    // Fixed direction toward the Sun in the cube's local frame: left, up, and front.
    static let illumination: [UInt32] = {
        let sun = unit(Vector(-0.55, 0.80, -0.70, 0))
        // Each spherical face lies in a 4D hyperplane, e.g. -z - 0.12w = 0
        // for the front face. Its outward normal is tangent to S³ on that face.
        let normals = [
            Vector(0,0,-1,-0.12), Vector(0,0,1,-0.12),
            Vector(-1,0,0,-0.12), Vector(1,0,0,-0.12),
            Vector(0,-1,0,-0.12), Vector(0,1,0,-0.12)
        ]
        return normals.map { normal in
            let diffuse = max(0, (unit(normal)*sun).sum())
            return UInt32(255 * (0.38 + 0.62*diffuse))
        }
    }()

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

private enum Dust {
    static let minimumDot = cos(0.6)
    static let points: [Vector] = {
        var seed: UInt32 = 0x893ab7d1
        func component() -> Double {
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            return Double(seed) / 2147483648.0 - 1
        }
        // Sample uniformly inside the 4D ball, then retain only the direction.
        var points: [Vector] = []
        points.reserveCapacity(8192)
        while points.count < 8192 {
            let v = Vector(component(), component(), component(), component())
            let lengthSquared = (v*v).sum()
            if lengthSquared > 0 && lengthSquared <= 1 {
                points.append(v / lengthSquared.squareRoot())
            }
        }
        return points
    }()
}

private func screenPosition(_ p: Vector) -> (x: Double, y: Double, depth: Double) {
    (320 + 420*p.x/p.z, 240 - 420*p.y/p.z, p.w/p.z)
}

private func drawDust(from frame: Frame) {
    for point in Dust.points {
        // The dot product of unit positions is the cosine of their geodesic distance.
        guard (frame.position*point).sum() > Dust.minimumDot else { continue }
        let p = cameraPoint(point, frame)
        guard p.z > 1e-7 else { continue }
        let sample = screenPosition(p)
        guard sample.x >= -0.5, sample.x < Double(Target.width) + 0.5,
              sample.y >= -0.5, sample.y < Double(Target.height) + 0.5 else { continue }
        let left = Int(floor(sample.x - 0.5)), top = Int(floor(sample.y - 0.5))
        for y in top...top+1 where y >= 0 && y < Target.height {
            for x in left...left+1 where x >= 0 && x < Target.width {
                let i = y*Target.width + x
                if sample.depth > Target.depth[i] {
                    Target.depth[i] = sample.depth
                    Target.pixels[i] = 0xffdfd5c7
                }
            }
        }
    }
}

private enum Cobblestone {
    // Four staggered rows of hand-sized stones. Both the joint offsets and
    // the per-stone variation repeat after 64 texels in either direction.
    static let tile: [UInt8] = (0..<4096).map { index in
        let x = Double(index % 64) + 0.5, y = Double(index / 64) + 0.5
        let phase = Double.pi / 32
        let py = y + 1.2*sin(x*phase*2)
        let row = Int(floor(py/16))
        let px = x + Double(row & 1)*8 + 1.4*sin(y*phase*3)
        let col = Int(floor(px/16))
        let dx = px - Double(col*16+8), dy = py - Double(row*16+8)
        // Signed distance to a rounded rectangle gives a recessed joint and bevel.
        let ax = abs(dx)-4.3, ay = abs(dy)-4.5
        let ox = max(ax,0), oy = max(ay,0)
        let inset = 3.0 - (ox*ox + oy*oy).squareRoot() - min(max(ax,ay),0)
        let bevel = min(1, max(0, inset/1.6))
        let stone = ((col & 3)*13 + (row & 3)*23) % 37
        var noise = UInt32(index+1) &* 2654435761
        noise = (noise ^ (noise >> 16)) &* 2246822519
        let grain = Double(noise >> 28) - 7
        let light = 105 + Double(stone) - (dx+dy)*1.6
        return UInt8(48 + bevel*light + grain)
    }
}

private struct ScreenPoint {
    let x, y, depth: Double
    let texture: SIMD3<Double>
}

private func project(_ p: Vector, plane: Int) -> ScreenPoint {
    // Along any one pixel ray, w/z is proportional to cot(geodesic distance).
    // It increases toward the camera and interpolates linearly on screen.
    let f = Scene.camera
    let world = p.x*f.right + p.y*f.up + p.z*f.forward + p.w*f.position
    // Undo the cube's initial rotation to recover homogeneous cube coordinates.
    let localZ = 0.8*world.z - 0.6*world.w
    let localW = 0.6*world.z + 0.8*world.w
    let u = plane == 1 ? localZ : world.x
    let v = plane == 2 ? localZ : world.y
    // Ratios of these interpolants give perspective-correct face coordinates.
    let texture = SIMD3(u, v, localW) / p.z
    let sample = screenPosition(p)
    return ScreenPoint(x: sample.x, y: sample.y, depth: sample.depth, texture: texture)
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

private func draw(_ a: Vector, _ b: Vector, _ c: Vector, face: Int) {
    // A great-circle edge stays within any homogeneous half-space containing
    // both endpoints. Reject invisible branches without changing their vertices.
    for normal in Target.viewportPlanes {
        if max((a*normal).sum(), (b*normal).sum(), (c*normal).sum()) < 0 { return }
    }

    let plane = face / 2
    let near = 1e-7
    guard max(a.z, b.z, c.z) >= near else { return }
    if min(a.z, b.z, c.z) >= near {
        let p = project(a, plane: plane), q = project(b, plane: plane), r = project(c, plane: plane)
        if abs(edge(p, q, r.x, r.y)) <= 400 {
            rasterize(p, q, r, color: triangleColor(a), light: Cube.illumination[face])
            return
        }
    } else {
        // Perspective division is singular at z=0. Measure the front portion,
        // but always subdivide the original spherical triangle.
        let front = clipped([a,b,c], normal: Vector(0,0,1,0), offset: near).map { project($0, plane: plane) }
        guard front.count >= 3 else { return }
        var twiceArea = 0.0
        for i in 1..<front.count-1 {
            twiceArea += abs(edge(front[0], front[i], front[i+1].x, front[i+1].y))
        }
        if twiceArea <= 400 {
            let color = triangleColor(a)
            for i in 1..<front.count-1 {
                rasterize(front[0], front[i], front[i+1], color: color, light: Cube.illumination[face])
            }
            return
        }
    }
    let ab = unit(a+b), bc = unit(b+c), ca = unit(c+a)
    draw(a, ab, ca, face: face)
    draw(b, bc, ab, face: face)
    draw(c, ca, bc, face: face)
    draw(ab, bc, ca, face: face)
}

private func rasterize(_ p: ScreenPoint, _ q: ScreenPoint, _ r: ScreenPoint, color: UInt32, light: UInt32) {
    let twiceArea = edge(p, q, r.x, r.y)
    guard abs(twiceArea) > 1e-12 else { return }
    // Clamp in floating point before converting very distant projections to wasm32 Int.
    let left = ceil(max(0, min(p.x,q.x,r.x) - 0.5))
    let right = floor(min(Double(Target.width-1), max(p.x,q.x,r.x) - 0.5))
    let top = ceil(max(0, min(p.y,q.y,r.y) - 0.5))
    let bottom = floor(min(Double(Target.height-1), max(p.y,q.y,r.y) - 0.5))
    guard left <= right && top <= bottom else { return }
    let tile = Cobblestone.tile
    // Retain a subtle first-corner tint so the subdivision stays visible.
    let red = (168 + (color & 255)/3) * light / 255
    let green = (168 + ((color >> 8) & 255)/3) * light / 255
    let blue = (168 + ((color >> 16) & 255)/3) * light / 255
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
                let tex = u*p.texture + v*q.texture + w*r.texture
                // Two repeats across each 0.24-unit face.
                let scale = (128 / 0.24) / tex.z
                let tx = Int(floor(tex.x*scale + 64)) & 63
                let ty = Int(floor(tex.y*scale + 64)) & 63
                let value = UInt32(tile[ty*64 + tx])
                Target.pixels[i] = 0xff000000 | (value*red/255)
                    | ((value*green/255) << 8) | ((value*blue/255) << 16)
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
        draw(vertices[Cube.indices[i]], vertices[Cube.indices[i+1]], vertices[Cube.indices[i+2]], face: i/6)
    }
    drawDust(from: Scene.camera)
    return Target.pixels
}
