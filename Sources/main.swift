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
    static let ringCount = 26
    // The two end faces are at angular offsets ±π/N from the cube center.
    static let halfWidth = tan(Double.pi / Double(ringCount))
    static let corners: [Vector] = (0..<8).map { i in
        let x = i & 1 == 0 ? -halfWidth : halfWidth
        let y = i & 2 == 0 ? -halfWidth : halfWidth
        let z = i & 4 == 0 ? -halfWidth : halfWidth
        return unit(Vector(x, y, z, 1))
    }
    static let normals = [
        Vector(0,0,-1,-halfWidth), Vector(0,0,1,-halfWidth),
        Vector(-1,0,0,-halfWidth), Vector(1,0,0,-halfWidth),
        Vector(0,-1,0,-halfWidth), Vector(0,1,0,-halfWidth)
    ]

    static let indices = [
        0,2,3, 0,3,1,  4,5,7, 4,7,6,
        0,4,6, 0,6,2,  1,3,7, 1,7,5,
        0,1,5, 0,5,4,  2,6,7, 2,7,3
    ]
}

private enum World {
    static let intersection: Frame = {
        var frame = Frame()
        rotate(&frame.position, &frame.forward, atan2(0.6, 0.8))
        return frame
    }()
    static let sun = unit(-0.55*intersection.right + 0.80*intersection.up - 0.70*intersection.forward)
}

private func illumination(_ normal: Vector, toward sun: Vector, ambient: Double = 0.38) -> UInt32 {
    UInt32(255 * (ambient + (1 - ambient) * max(0, (unit(normal)*sun).sum())))
}

private struct RingCube {
    let basis: Frame
    struct Face {
        let index: Int
        let tile: [UInt32]
    }
    let faces: [Face]

    static let construction: [RingCube] = {
        let origin = World.intersection
        var cubes: [RingCube] = []
        var tiles = Array(repeating: [UInt32](), count: 256)
        for horizontal in [true, false] {
            for step in 0..<Cube.ringCount {
                let crossing = step == 0 || step == Cube.ringCount/2
                if crossing && !horizontal { continue }
                let angle = 2 * Double.pi * Double(step) / Double(Cube.ringCount)
                var basis = origin
                if horizontal {
                    rotate(&basis.position, &basis.right, angle)
                } else {
                    rotate(&basis.position, &basis.up, angle)
                }
                // Exclude the shared end faces along each connected axis.
                var faces = [0, 1]
                if !crossing { faces += horizontal ? [4, 5] : [2, 3] }
                let localSun = cameraPoint(World.sun, basis)
                let bakedFaces = faces.map { face in
                    let light = illumination(Cube.normals[face], toward: localSun)
                    let index = Int(light)
                    if tiles[index].isEmpty {
                        tiles[index] = Cobblestone.tile.map {
                            let gray = UInt32($0) * light / 255
                            return 0xff000000 | gray | (gray << 8) | (gray << 16)
                        }
                    }
                    return Face(index: face, tile: tiles[index])
                }
                cubes.append(RingCube(basis: basis, faces: bakedFaces))
            }
        }
        return cubes
    }()
}

private enum Target {
    static let viewportPlanes: [Vector] = [
        Vector(420,0,320,0), Vector(-420,0,320,0),
        Vector(0,420,240,0), Vector(0,-420,240,0)
    ]
    static let width = 640, height = 480
    static let pixels = UnsafeMutablePointer<UInt32>.allocate(capacity: width * height)
    static let background: UInt32 = 0xff21150e
    static let depth = UnsafeMutablePointer<Double>.allocate(capacity: width * height)
}

// Work in the camera's orthonormal 4D basis. Normalization and great-circle
// midpoints in this basis are identical to those in world coordinates.
private func cameraPoint(_ p: Vector, _ f: Frame) -> Vector {
    Vector((p*f.right).sum(), (p*f.up).sum(), (p*f.forward).sum(), (p*f.position).sum())
}

private func localCamera(_ world: Frame, in basis: Frame) -> Frame {
    Frame(position: cameraPoint(world.position, basis),
          right: cameraPoint(world.right, basis),
          up: cameraPoint(world.up, basis),
          forward: cameraPoint(world.forward, basis))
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

private func blend(_ color: UInt32, over backdrop: UInt32, opacity: Double) -> UInt32 {
    let visibility = UInt32(min(1, max(0, opacity)) * 256)
    let remainder = 256 - visibility
    func channel(_ shift: Int) -> UInt32 {
        let source = (color >> shift) & 255
        let background = (backdrop >> shift) & 255
        return ((visibility * source + remainder * background) >> 8) << shift
    }
    return 0xff000000 | channel(0) | channel(8) | channel(16)
}

private func drawDust(from frame: Frame) {
    var visible: [Vector] = []
    for point in Dust.points {
        // The dot product of unit positions is the cosine of their geodesic distance.
        guard (frame.position*point).sum() > Dust.minimumDot else { continue }
        let p = cameraPoint(point, frame)
        guard p.z > 1e-7 else { continue }
        let sample = screenPosition(p)
        guard sample.x >= -0.5, sample.x < Double(Target.width) + 0.5,
              sample.y >= -0.5, sample.y < Double(Target.height) + 0.5 else { continue }
        visible.append(p)
    }
    // Composite transparent particles from far to near over the rendered scene.
    visible.sort { $0.w < $1.w }
    for p in visible {
        let sample = screenPosition(p)
        let left = Int(floor(sample.x - 0.5)), top = Int(floor(sample.y - 0.5))
        let t = min(1, (p.w - Dust.minimumDot) / (1 - Dust.minimumDot))
        let opacity = t*t*(3 - 2*t)
        for y in top...top+1 where y >= 0 && y < Target.height {
            for x in left...left+1 where x >= 0 && x < Target.width {
                let i = y*Target.width + x
                if sample.depth > Target.depth[i] {
                    Target.pixels[i] = blend(0xffdfd5c7, over: Target.pixels[i], opacity: opacity)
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

private enum Surface {
    case cobblestone(plane: Int, tile: [UInt32])
    case planet(tile: [UInt32])
}

private struct Planet {
    let basis: Frame
    let texture: [UInt32]
    static let radius = 0.075
    static let bodies: [Planet] = {
        var mars = World.intersection
        rotate(&mars.position, &mars.forward, -0.25)

        var ocean = World.intersection
        rotate(&ocean.position, &ocean.forward, -1.6)
        rotate(&ocean.position, &ocean.right, 0.8)
        rotate(&ocean.position, &ocean.up, 0.8)
        return [Planet(basis: mars, texture: bake(in: mars, color: rust)),
                Planet(basis: ocean, texture: bake(in: ocean, color: continents))]
    }()

    struct Triangle {
        let a, b, c: Int
    }

    static let mesh: (vertices: [Vector], triangles: [Triangle]) = {
        let sectors = 15, bands = 11
        var vertices = [Vector(0, -sin(radius), 0, cos(radius))]
        for band in 1..<bands {
            let latitude = Double.pi * (Double(band)/Double(bands) - 0.5)
            for sector in 0..<sectors {
                let longitude = 2 * Double.pi * Double(sector)/Double(sectors)
                vertices.append(Vector(sin(radius)*cos(latitude)*cos(longitude),
                                       sin(radius)*sin(latitude),
                                       sin(radius)*cos(latitude)*sin(longitude), cos(radius)))
            }
        }
        let north = vertices.count
        vertices.append(Vector(0, sin(radius), 0, cos(radius)))
        var triangles: [Triangle] = []
        func add(_ a: Int, _ b: Int, _ c: Int) {
            triangles.append(Triangle(a: a, b: b, c: c))
        }
        for j in 0..<sectors {
            let a = 1+j, b = 1+(j+1)%sectors
            add(0, a, b)
            for band in 0..<bands-2 {
                let lo = a+band*sectors, next = b+band*sectors
                add(lo, lo+sectors, next)
                add(next, lo+sectors, next+sectors)
            }
            add(a+(bands-2)*sectors, north, b+(bands-2)*sectors)
        }
        return (vertices, triangles)
    }()

    // One square octahedral map covers the whole sphere. Fold the lower
    // hemisphere into the four corners of the square.
    static let size = 512
    static func fold(_ x: Double, _ y: Double) -> Double {
        (x < 0 ? -1 : 1) * (1 - abs(y))
    }

    static func bake(in basis: Frame, color: (Vector, UInt32) -> UInt32) -> [UInt32] {
        let sun = cameraPoint(World.sun, basis)
        let normalW = -tan(radius)
        return (0..<size*size).map { i in
            let u = (Double(i % size) + 0.5) * 2 / Double(size) - 1
            let v = (Double(i / size) + 0.5) * 2 / Double(size) - 1
            let z = 1 - abs(u) - abs(v)
            let direction = unit(Vector(z < 0 ? fold(u,v) : u, z < 0 ? fold(v,u) : v, z, 0))
            let normal = Vector(direction.x, direction.y, direction.z, normalW)
            let light = illumination(normal, toward: sun, ambient: 0.15)
            return color(direction, light)
        }
    }

    static func rust(_ direction: Vector, _ light: UInt32) -> UInt32 {
        let xyz = direction * 31 + Vector(repeating: 31.5)
        let x = Int(xyz.x), y = Int(xyz.y), zIndex = Int(xyz.z)
        var hash = UInt32(x + 64*y + 4096*zIndex) &* 2654435761
        hash = (hash ^ (hash >> 16)) &* 2246822519
        let mottling = sin(xyz.x*0.23 + sin(xyz.z*0.32)) * cos(xyz.y*0.17 - xyz.z*0.09)
        let red = UInt32(157 + 42*mottling + Double(hash >> 27)) * light / 255
        return red | ((red*45/100) << 8) | ((red/4) << 16)
    }

    static func continents(_ direction: Vector, _ light: UInt32) -> UInt32 {
        // Evaluate terrain in 3D so coastlines join across the texture's seams.
        let x = direction.x, y = direction.y, z = direction.z
        let broad = sin(3*x + 2*z + sin(4*y)) + 0.75*cos(4*y - 2*z + x)
        let detail = 0.28*sin(11*x + 6*y)*cos(9*z - 4*x) + 0.09*sin(27*y + 18*z)
        let height = broad + detail
        let red, green, blue: UInt32
        if height > 0.18 {
            red = UInt32(49 + 18*height)
            green = UInt32(143 + 22*height)
            blue = 51
        } else {
            let shallow = max(0, 1 + height - 0.18)
            red = 17
            green = UInt32(73 + 60*shallow)
            blue = UInt32(167 + 41*shallow)
        }
        return red*light/255 | ((green*light/255) << 8) | ((blue*light/255) << 16)
    }

    static func coordinates(_ direction: SIMD3<Double>) -> SIMD2<Double> {
        let length = abs(direction.x) + abs(direction.y) + abs(direction.z)
        let x = direction.x / length, y = direction.y / length
        let u = direction.z < 0 ? fold(x,y) : x
        let v = direction.z < 0 ? fold(y,x) : y
        let limit = Double(size).nextDown
        return SIMD2(min(limit, (u+1) * Double(size/2)), min(limit, (v+1) * Double(size/2)))
    }
}

private struct ScreenPoint {
    let x, y, depth: Double
    let texture: SIMD3<Double>
}

private func project(_ p: Vector, surface: Surface, camera: Frame) -> ScreenPoint {
    // Along any one pixel ray, w/z is proportional to cot(geodesic distance).
    // It increases toward the camera and interpolates linearly on screen.
    // The camera frame is expressed in the current object's coordinates.
    let local = p.x*camera.right + p.y*camera.up + p.z*camera.forward + p.w*camera.position
    let texture: SIMD3<Double>
    switch surface {
    case .cobblestone(let plane, _):
        texture = SIMD3(plane == 1 ? local.z : local.x, plane == 2 ? local.z : local.y, local.w) / p.z
    case .planet:
        texture = SIMD3(local.x, local.y, local.z) / p.z
    }
    let sample = screenPosition(p)
    return ScreenPoint(x: sample.x, y: sample.y, depth: sample.depth, texture: texture)
}

private func edge(_ a: ScreenPoint, _ b: ScreenPoint, _ x: Double, _ y: Double) -> Double {
    (b.x-a.x)*(y-a.y) - (b.y-a.y)*(x-a.x)
}

private func draw(_ a: Vector, _ b: Vector, _ c: Vector, surface: Surface, camera: Frame) {
    // A great-circle edge stays within any homogeneous half-space containing
    // both endpoints. Reject invisible branches without changing their vertices.
    for normal in Target.viewportPlanes {
        if max((a*normal).sum(), (b*normal).sum(), (c*normal).sum()) < 0 { return }
    }

    let near = 1e-7
    guard max(a.z, b.z, c.z) >= near else { return }
    if min(a.z, b.z, c.z) >= near {
        let p = project(a, surface: surface, camera: camera), q = project(b, surface: surface, camera: camera), r = project(c, surface: surface, camera: camera)
        if abs(edge(p, q, r.x, r.y)) <= 400 {
            rasterize(p, q, r, surface: surface)
            return
        }
    } else {
        // Perspective division is singular at z=0. Measure the front portion,
        // but always subdivide the original spherical triangle.
        let front = clipped([a,b,c], normal: Vector(0,0,1,0), offset: near).map { project($0, surface: surface, camera: camera) }
        guard front.count >= 3 else { return }
        var twiceArea = 0.0
        for i in 1..<front.count-1 {
            twiceArea += abs(edge(front[0], front[i], front[i+1].x, front[i+1].y))
        }
        if twiceArea <= 400 {
            for i in 1..<front.count-1 {
                rasterize(front[0], front[i], front[i+1], surface: surface)
            }
            return
        }
    }
    let ab = unit(a+b), bc = unit(b+c), ca = unit(c+a)
    draw(a, ab, ca, surface: surface, camera: camera)
    draw(b, bc, ab, surface: surface, camera: camera)
    draw(c, ca, bc, surface: surface, camera: camera)
    draw(ab, bc, ca, surface: surface, camera: camera)
}

private func rasterize(_ p: ScreenPoint, _ q: ScreenPoint, _ r: ScreenPoint, surface: Surface) {
    var a = p, b = q, c = r
    if a.y > b.y { swap(&a, &b) }
    if b.y > c.y { swap(&b, &c) }
    if a.y > b.y { swap(&a, &b) }
    let area = edge(a, b, c.x, c.y)
    guard abs(area) > 1e-12 else { return }
    let top = ceil(max(0, a.y - 0.5)), bottom = floor(min(Double(Target.height-1), c.y - 0.5))
    guard top <= bottom else { return }

    // Depth and homogeneous texture coordinates are affine in screen space.
    let dxB = (c.y-a.y)/area, dxC = (a.y-b.y)/area
    let depthStep = dxB*(b.depth-a.depth) + dxC*(c.depth-a.depth)
    let texStep = dxB*(b.texture-a.texture) + dxC*(c.texture-a.texture)
    let tile: [UInt32], size: Int
    switch surface {
    case .cobblestone(_, let pixels): tile = pixels; size = 64
    case .planet(let pixels): tile = pixels; size = Planet.size
    }

    func coordinates(_ tex: SIMD3<Double>) -> SIMD2<Double> {
        switch surface {
        case .cobblestone:
            // Interpolate unwrapped coordinates; wrap only at the texture lookup.
            return SIMD2(tex.x, tex.y) * ((64 / Cube.halfWidth) / tex.z) + SIMD2(repeating: 64)
        case .planet: return Planet.coordinates(tex)
        }
    }

    let mask = size-1
    for y in Int(top)...Int(bottom) {
        let sy = Double(y)+0.5
        let t = (sy-a.y)/(c.y-a.y)
        let longX = a.x + t*(c.x-a.x)
        let lower = sy < b.y
        let start = lower ? a : b, end = lower ? b : c
        // At a flat bottom, the short edge is horizontal; use its other end.
        let shortX = start.y == end.y ? start.x : start.x + (sy-start.y)/(end.y-start.y)*(end.x-start.x)
        let left = ceil(max(0, min(longX,shortX)-0.5))
        let right = floor(min(Double(Target.width-1), max(longX,shortX)-0.5))
        guard left <= right else { continue }
        let centerOffset = left + 0.5 - longX
        var tex = a.texture + t*(c.texture-a.texture) + centerOffset*texStep
        var depth = a.depth + t*(c.depth-a.depth) + centerOffset*depthStep
        let rayY = (240-sy)/420
        func visibility(_ x: Int, _ d: Double) -> Double {
            let rayX = (Double(x)+0.5-320)/420
            return 0.6 + 0.4*d/(rayX*rayX + rayY*rayY + 1 + d*d).squareRoot()
        }
        var x = Int(left)
        while x <= Int(right) {
            // Area alone does not bound the width of a thin triangle.
            var steps = min(15, Int(right)-x)
            var endTex = tex + Double(steps)*texStep
            if case .planet = surface {
                // Octahedral coordinates can jump across the back hemisphere's
                // axes. Keep each interpolation interval on one patch.
                while steps > 1 && ((tex.x < 0) != (endTex.x < 0) ||
                                    (tex.y < 0) != (endTex.y < 0) ||
                                    (tex.z < 0) != (endTex.z < 0)) {
                    steps /= 2
                    endTex = tex + Double(steps)*texStep
                }
            }
            let endDepth = depth + Double(steps)*depthStep
            let reciprocal = steps == 0 ? 0 : 1/Double(steps)
            var uv = coordinates(tex)
            let uvStep = (coordinates(endTex)-uv)*reciprocal
            var opacity = visibility(x, depth)
            let opacityStep = (visibility(x+steps, endDepth)-opacity)*reciprocal
            let first = y*Target.width+x
            for i in first...first+steps {
                if depth > Target.depth[i] {
                    Target.depth[i] = depth
                    let tx = Int(floor(uv.x)) & mask, ty = Int(floor(uv.y)) & mask
                    Target.pixels[i] = blend(tile[ty*size+tx], over: Target.background, opacity: opacity)
                }
                uv += uvStep
                opacity += opacityStep
                depth += depthStep
            }
            x += steps+1
            tex = endTex + texStep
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
    Target.pixels.update(repeating: Target.background, count: count)
    Target.depth.update(repeating: -.infinity, count: count)
    let worldCamera = Scene.camera
    for cube in RingCube.construction {
        let camera = localCamera(worldCamera, in: cube.basis)
        let vertices = Cube.corners.map { cameraPoint($0, camera) }
        for face in cube.faces {
            for i in stride(from: face.index*6, to: face.index*6+6, by: 3) {
                draw(vertices[Cube.indices[i]], vertices[Cube.indices[i+1]], vertices[Cube.indices[i+2]],
                     surface: .cobblestone(plane: face.index/2, tile: face.tile), camera: camera)
            }
        }
    }
    for planet in Planet.bodies {
        let camera = localCamera(worldCamera, in: planet.basis)
        let vertices = Planet.mesh.vertices.map { cameraPoint($0, camera) }
        for triangle in Planet.mesh.triangles {
            draw(vertices[triangle.a], vertices[triangle.b], vertices[triangle.c],
                 surface: .planet(tile: planet.texture), camera: camera)
        }
    }
    drawDust(from: Scene.camera)
    return Target.pixels
}
