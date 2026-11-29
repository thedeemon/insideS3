# Inside S³

Build with the Embedded Swift 6.4.3 WASM SDK and serve the directory.

```sh
sh build.sh
python3 -m http.server 8000
```

Open <http://localhost:8000/>. Use W/S, A/D and Q/E to move forward/back, left/right and down/up. The arrows turn the camera, Z/C roll it, and R restores the starting view.

The camera lives on the unit three-sphere in four dimensions. Its right, up and forward vectors form an orthonormal tangent frame. The renderer projects the initial direction of the shortest great-circle path to each vertex through a perspective camera. Moving rotates the camera position and the corresponding tangent axis together.

Two perpendicular great circles each carry 26 cubes. The rings share the starting cube, centered about 0.644 sphere radii ahead, and the cube at its antipode. A local half-width of tan(π/26) makes neighboring end faces coincide around each closed loop. Swift renders the 640 × 480 RGBA buffer in WebAssembly, and JavaScript handles keyboard input and displays the pixels.

The mesh uses eight shared vertices and twelve indexed triangles. Triangles larger than 200 square pixels split into four at normalized 4D edge midpoints. Each face selects a cobblestone tile with its sunlight baked in. Faces with matching illumination share a tile. At the screen edges, only pixel coverage is cropped, so crossing an edge preserves the subdivision pattern. Swift generates a seamless 64 × 64 cobblestone tile on the first frame. It repeats twice in each direction per face using perspective-correct texture coordinates. The rasterizer interpolates depth at each pixel and keeps the nearest surface.

A Mars-like sphere floats 0.25 radians from the near intersection along the axis perpendicular to both meridians, toward the initial camera. Its 300 triangles sample one 512 × 512 octahedral texture with rust-colored noise and directional sunlight baked across the sphere. A second sphere of the same radius sits above and to the right of Mars in the starting view, offset from both its axis and the meridian plane. Its baked texture depicts green continents and blue oceans. Distance fog is applied at render time.

A fixed seed distributes 8,192 stationary dust points uniformly over S³. Points within 0.6 sphere radii of the camera draw as depth-tested, untextured 2 × 2 particles.
