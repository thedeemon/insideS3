# Inside S³
 
Flying inside a non-euclidean 3D space of 3-sphere, in a browser using WebAssembly.

![shot1](screenshots/shot1.png)

![shot2](screenshots/shot2.png)

![shot3](screenshots/shot3.png)

![shot4](screenshots/shot4.png)

[Live demo here](https://infognition.com/stuff/3sphere/index.htm)

Build with the Embedded Swift 6.4.3 WASM SDK and serve the directory.

```sh
sh build.sh
python3 -m http.server 8000
```

Open <http://localhost:8000/>. Use W/S, A/D and Q/E to move forward/back, left/right and down/up. The arrows turn the camera, Z/C roll it, and R restores the starting view.

## Why a three-sphere has four coordinates

Imagine a traveler confined to the surface of an ordinary globe. The traveler can move in two independent directions. We can describe their position with three Cartesian coordinates, provided that the point stays a fixed distance from the globe's center. The surface therefore has two dimensions and is called a *two-sphere*, $S^2$.

The **unit three-sphere**, $S^3$, follows the same pattern one dimension higher. A position is a vector $P$ in four-dimensional Euclidean space whose coordinates satisfy

$$
p_1^2+p_2^2+p_3^2+p_4^2=1.
$$

The constraint leaves three independent directions of motion at each point. To see which directions are allowed, imagine following a path $P(t)$ on the sphere. Differentiating $P(t)\cdot P(t)=1$ gives $P(t)\cdot P'(t)=0$. In other words, every possible velocity is perpendicular to the current position vector. These velocities form a three-dimensional *tangent space*. This is where the camera measures directions such as right, up, and forward.

## Walking straight in curved space

Let $C$ be the camera's position and $F$ its unit forward direction, so $C\cdot F=0$. Walking straight ahead traces a *great circle*, the intersection of the sphere with the plane through the origin spanned by $C$ and $F$. After traveling a distance $s$ on the unit sphere, the camera reaches

$$
C(s)=C\cos s+F\sin s.
$$

The formula keeps the camera on the sphere because the squared length of $C(s)$ is $\cos^2 s+\sin^2 s=1$. Its new forward direction is the tangent to the path, $C'(s)=-C\sin s+F\cos s$. These two equations explain why the program implements forward motion by rotating the **position and forward vectors together**. Turning in place instead rotates two tangent directions while keeping the position fixed.

## Finding the direction to a point

Suppose the camera at $C$ looks toward a point $P$. Their dot product gives the cosine of the angle between their position vectors. On the unit sphere this angle also equals the length of the shorter great-circle arc between them, so their distance is $\theta=\arccos(C\cdot P)$.

What the camera needs for drawing is the direction in which that arc *starts*. Remove the component of $P$ parallel to $C$ to obtain the tangent vector

$$
T=P-(P\cdot C)C.
$$

This vector lies in the great-circle plane and points along the shorter arc toward $P$. Its length is $\sin\theta$, so $T/\sin\theta$ is the unit viewing direction. There are two exceptional cases. At $P=C$ the distance is zero. At the antipode $P=-C$, every initial direction leads to $P$ after a distance of $\pi$. In both cases $T=0$ and there is no unique screen position.

## From viewing direction to pixels

The camera stores three mutually perpendicular unit directions $R$, $U$, and $F$ for right, up, and forward. Together with $C$ they form a basis for four-dimensional space. The Swift function `cameraPoint` expresses $P$ in that basis using four dot products:

$$
X=P\cdot R,\qquad Y=P\cdot U,\qquad Z=P\cdot F,\qquad W=P\cdot C.
$$

Since $R$, $U$, and $F$ are all perpendicular to $C$, subtracting $(P\cdot C)C$ leaves the first three dot products unchanged. Thus **$(X,Y,Z)$ are already the components of $T$** in the camera's tangent space.

Now place an imaginary image plane one unit forward in that tangent space. For $Z>0$, the ray along $(X,Y,Z)$ meets the plane at $(X/Z,Y/Z,1)$. Dividing the direction by $\sin\theta$ first would produce exactly the same ratios. This cancellation lets `screenPosition` project a point without computing an angle or normalizing a direction.

For the 640 × 480 image, the center is $(320,240)$ and the focal length is 420 pixels. The final projection is

$$
x_{\rm screen}=320+420\frac{X}{Z},\qquad
y_{\rm screen}=240-420\frac{Y}{Z}.
$$

The minus sign accounts for image rows increasing downward while $U$ points upward. A point with $Z<0$ is behind the camera; a direction with $Z=0$ runs parallel to the image plane. The renderer clips triangles against a small positive forward threshold before dividing by $Z$, so a triangle can remain partly visible as it crosses the camera plane.

**Worked example.** At the initial camera orientation, take $P=(1,0,2,2)/3$. Its squared length is $(1+4+4)/9=1$, and its camera coordinates equal its world coordinates. Since $X/Z=1/2$ and $Y/Z=0$, it appears at $(530,240)$, exactly 210 pixels to the right of center.

## Which point is closer?

Several points along the same great-circle ray project to the same pixel. The renderer uses the fourth coordinate to decide which surface is visible. If the unit viewing direction has forward component $f>0$, a point at distance $\theta$ along the ray has $Z=f\sin\theta$ and $W=\cos\theta$. The value stored for depth is therefore

$$
d=\frac{W}{Z}=\frac{\cot\theta}{f}.
$$

For a given pixel, $f$ is fixed. As distance increases from zero toward $\pi$, the cotangent decreases, so **the larger depth value belongs to the nearer surface**. A depth of zero corresponds to a quarter-turn around the sphere. Beyond that distance depth becomes negative, and the same comparison still works.
