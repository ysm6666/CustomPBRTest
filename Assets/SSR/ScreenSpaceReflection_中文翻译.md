# 屏幕空间反射（Screen Space Reflection, SSR）

> 原文：[Screen Space Reflection | 3D Game Shaders For Beginners](https://lettier.github.io/3d-game-shaders-for-beginners/screen-space-reflection.html)（David Lettier）
>
> *注：原文示例代码基于 Panda3D 引擎，其观察空间（View Space）中 **Y 轴代表深度（朝屏幕内）**，而 Unity / OpenGL 中是 **Z 轴代表深度**。阅读代码里的 `.y` 深度部分时可对应理解为 `.z`。*

---

添加反射能让场景瞬间变得扎实真实。湿润或光滑的物体会立刻活起来，没有什么比反射更能表现水和金属质感了。

在之前的照明章节里，你模拟过光源在物体表面的镜像反射——也就是高光反射（Specular Reflection）。回想一下，高光是通过反射后的光线方向计算的。类似地，利用 **屏幕空间反射（SSR）**，你可以模拟**场景中其他物体**的反射，而不局限于光源：光线不再只从光源出发经表面弹进相机，而是从场景中的某个物体出发，经当前表面弹射再进入相机。

SSR 的核心原理是**只利用屏幕图像自己，把屏幕图像反射到自己身上**。对比一下立方体贴图（Cube Mapping）：立方体贴图需要周围六个方向的六张纹理，从场景某点发射射线打到包围场景的立方体内部；而在 SSR 中，你是从屏幕上的某个点发射射线，打到**同一个屏幕上的另一个点**。通过把屏幕反射到它自己身上，就能营造出反射的错觉。这套错觉在大多数情况下都成立，但正如下文会看到的，SSR 在部分场景下也会失效。

---

## 光线步进（Ray Marching）

屏幕空间反射使用一种称为 **光线步进（Ray Marching）** 的技术，来确定每个片元的反射位置。光线步进就是不断延长或缩短某条向量，去探测或采样空间信息的过程。SSR 中的这条射线，就是位置向量沿法线反射得到的反射向量。

直观来看：一束光击中场景里的某个点并弹开，沿反射位置向量的反方向传播，击中当前片元后再沿位置向量反方向传播，最终进入相机镜头，让你在当前片元看到那个被反射点的颜色。SSR 做的就是**逆向追踪这条光路**。它试图找出光线从哪里弹射过来并击中了当前片元。在每一步迭代中，算法沿着反射射线采样场景的位置或深度，询问射线是否与场景几何体相交。如果相交，该位置就可能是被当前片元反射的候选点。

理想情况下，我们希望能用某种解析方法直接算出第一个精确交点（因为只有第一个交点才是真正应该被反射的有效点）。但现实中它更像在玩“战舰棋”：你看不到交点在哪，只能从反射射线起点出发，一边往前走一边报坐标，每次询问“有没有撞到东西”；一旦撞到了，就在那片区域附近继续试探，希望能找到精确的交点。

> **原文配图说明**：使用光线步进计算每个片元反射点的示意图。亮绿色箭头为顶点法线，亮蓝色箭头为观察空间位置向量，亮红色向量为在观察空间中步进的反射射线。

---

## 顶点位置（Vertex Positions）

和 SSAO 一样，你需要观察空间（View Space）下的顶点位置（即通过位置缓冲纹理获取）。

---

## 顶点法线（Vertex Normals）

为了计算反射方向，你也需要观察空间下的顶点法线。

如果改用法线贴图（Normal Map）而不是原始顶点法线，反射效果就会顺着水面波纹起伏，而不是死板的平面镜面反射。要使用法线贴图，只需像常规光照计算那样把法线贴图从切线空间变换到观察空间即可。

---

## 位置变换（Position Transformations）

和 SSAO 一样，SSR 需要在**屏幕空间**与**观察空间**之间来回切换。你需要相机的投影矩阵（`lensProjection`）把点从观察空间变换到裁剪空间（Clip Space），再变换到 UV 空间。进入 UV 空间后，就能去采样场景纹理中离当前采样点最近的表面位置。这就是“屏幕空间反射”里“屏幕空间”的含义——因为所谓“屏幕”，其实就是一张通过 UV 映射到屏幕矩形上的 2D 纹理。

---

## 反射 UV 坐标（Reflected UV Coordinates）

实现 SSR 有几种不同路线。本示例代码的第一步，是为屏幕上的每个片元先算出一个**反射 UV 坐标**（当然你也可以跳过保存 UV 这一步，直接用最终场景图算反射颜色）。

回想一下，U 和 V 的取值都在 0 到 1 之间，屏幕本质上就是一张贴了 UV 的 2D 纹理。因此示例程序甚至不需要等到场景最终渲染完，就能先算出每个像素最终应该去采哪个 UV 坐标。算出来的反射 UV 可以存进一张帧缓冲纹理，等场景颜色渲染好后再去查表取色。

> **原文配图说明**：可视化反射 UV 坐标纹理。此时甚至还没渲染场景颜色，就已经能看出反射的大致轮廓。

### 1. 输入纹理与可调参数

```glsl
//...

uniform mat4 lensProjection;

uniform sampler2D positionTexture;
uniform sampler2D normalTexture;

//...
```

你需要相机的投影矩阵，以及观察空间下插值后的位置纹理和法线纹理。

```glsl
// ...

float maxDistance = 15;
float resolution  = 0.3;
int   steps       = 10;
float thickness   = 0.5;

// ...
```

和其他后处理效果一样，SSR 也有几个关键可调参数。面对复杂几何体时，调出理想的反射往往需要花点时间反复微调：

- **`maxDistance`**：控制片元最远能反射多远，即反射射线的最大长度。
- **`resolution`**：控制**第一阶段（粗略步进）**沿射线前进时跳过多少个像素。`resolution` 范围在 `0` 到 `1` 之间：`0` 不会产生任何反射，`1` 表示沿射线逐像素步进（在 `maxDistance` 很大时会显著拖慢帧率）。第一阶段的目标是找出射线进入或穿到某个几何体背后的大概位置。
- **`steps`**：控制**第二阶段（精细二分查找）**的迭代次数，用来在粗略命中的区域附近找出射线刚刚撞上几何体的精确交点。
- **`thickness`**：控制“什么深度差才算有效命中”的容差阈值。理想状况下，我们希望射线恰好停在相机捕获到的表面深度上；但离散步进没那么精确，因此 `thickness` 给了射线一点容错区间。通常希望 `thickness` 尽可能小，只比采样到的表面深度略深一点点即可。
  - `thickness` 越大，反射越容易在某些地方出现**拖影/涂抹（smear）**；
  - `thickness` 越小，反射又容易出现**细小孔洞和狭窄断层噪点**。

### 2. 计算观察空间下的起点与终点

```glsl
// ...

vec2 texSize  = textureSize(positionTexture, 0).xy;
vec2 texCoord = gl_FragCoord.xy / texSize;

vec4 positionFrom     = texture(positionTexture, texCoord);
vec3 unitPositionFrom = normalize(positionFrom.xyz);
vec3 normal           = normalize(texture(normalTexture, texCoord).xyz);
vec3 pivot            = normalize(reflect(unitPositionFrom, normal));

// ...
```

获取当前片元的位置、法线和反射方向：
- `positionFrom` 是从相机指向当前片元位置的向量；
- `normal` 是当前片元插值后的法线方向；
- `pivot` 是单位长度的反射方向向量。

```glsl
// ...

vec4 startView = vec4(positionFrom.xyz + (pivot * 0), 1);
vec4 endView   = vec4(positionFrom.xyz + (pivot * maxDistance), 1);

// ...
```

在观察空间中算出反射射线的起点和终点。

### 3. 投影到屏幕像素空间

```glsl
// ...

vec4 startFrag    = startView;
// 投影到裁剪空间
startFrag         = lensProjection * startFrag;
// 透视除法
startFrag.xyz    /= startFrag.w;
// 转换到 [0, 1] UV 空间
startFrag.xy      = startFrag.xy * 0.5 + 0.5;
// 转换到片元/像素坐标
startFrag.xy     *= texSize;

vec4 endFrag      = endView;
endFrag           = lensProjection * endFrag;
endFrag.xyz      /= endFrag.w;
endFrag.xy        = endFrag.xy * 0.5 + 0.5;
endFrag.xy       *= texSize;

// ...
```

把观察空间的起点和终点投影到屏幕空间，得到对应像素坐标 `startFrag` 和 `endFrag`。现在知道了射线在屏幕上的起止像素，就能把射线当成画在屏幕上的一条线段，沿着它去采样 `positionTexture`。

注意：你也可以直接在观察空间步进，但那样很容易对屏幕位置纹理造成**欠采样或过采样**——一条在观察空间跑了很远的射线，投影到屏幕上可能只跨越了几个像素，在观察空间步进会反复采样同一个像素造成浪费。直接在屏幕空间沿线段步进，能更高效地覆盖射线实际经过的像素。

### 4. 计算屏幕步进增量与初始化状态

```glsl
// ...

vec2 frag  = startFrag.xy;
     uv.xy = frag / texSize;

// ...
```

第一阶段从射线起点像素开始，除以纹理尺寸即可转成 UV。

```glsl
// ...

float deltaX = endFrag.x - startFrag.x;
float deltaY = endFrag.y - startFrag.y;

// ...
```

算出终点与起点在 X、Y 方向跨越的像素数。

```glsl
// ...

float useX  = abs(deltaX) >= abs(deltaY) ? 1 : 0;
float delta = mix(abs(deltaY), abs(deltaX), useX) * clamp(resolution, 0, 1);

// ...
```

为了兼容横、竖、斜各种角度的线段，需要选出跨度更大的那个轴（`useX` 为 1 选 X 轴，为 0 选 Y 轴），乘以 `resolution` 得到第一阶段的总步进次数 `delta`。

```glsl
// ...

vec2 increment = vec2(deltaX, deltaY) / max(delta, 0.001);

// ...
```

算出每次迭代在 X 和 Y 上前进多少像素。当 `resolution = 1` 时，较大轴每次正好走 1 个像素，较小轴每次走不到 1 个像素；当 `resolution < 1` 时会跳过部分像素。举个例子：

```text
startFrag = (1, 4)
endFrag   = (10, 14)

deltaX = 10 - 1 = 9
deltaY = 14 - 4 = 10

resolution = 0.5
delta = 10 * 0.5 = 5

increment = (9, 10) / 5 = (1.8, 2)
```

此时 Y 方向每次跳过 2 个像素。

```glsl
// ...

float search0 = 0;
float search1 = 0;

// ...
```

为了在起点和终点之间插值移动，算法用比例系数 `search1 ∈ [0, 1]` 表示当前进度（0 为起点，1 为终点）；`search0` 用来记住**上一次未命中任何几何体的位置**，留给第二阶段二分查找使用。

```glsl
// ...

int hit0 = 0;
int hit1 = 0;

// ...
```

`hit0` 标记第一阶段是否命中，`hit1` 标记第二阶段是否命中。

```glsl
// ...

float viewDistance = startView.y;
float depth        = thickness;

// ...
```

`viewDistance` 表示射线上当前点离相机的深度距离（Panda3D 观察空间里 Y 轴朝屏幕内，其他引擎如 Unity/OpenGL 对应 Z 轴深度；若用深度缓冲而非位置纹理，就是对应的线性深度）。`depth` 则是当前射线深度与场景表面深度的差值，用来判断射线跑到场景表面的前面还是后面去了。

### 5. 第一阶段：粗略步进

```glsl
// ...

for (i = 0; i < int(delta); ++i) {
    frag += increment;
    uv.xy = frag / texSize;
    positionTo = texture(positionTexture, uv.xy);

    search1 = mix(
        (frag.y - startFrag.y) / deltaY,
        (frag.x - startFrag.x) / deltaX,
        useX
    );

    viewDistance = (startView.y * endView.y) / mix(endView.y, startView.y, search1);
    depth        = viewDistance - positionTo.y;

    if (depth > 0 && depth < thickness) {
        hit0 = 1;
        break;
    } else {
        search0 = search1;
    }
}

// ...
```

注意这里插值射线深度 `viewDistance` 的写法：

```glsl
// 错误：直接线性插值
viewDistance = mix(startView.y, endView.y, search1);

// 正确：透视校正插值
viewDistance = (startView.y * endView.y) / mix(endView.y, startView.y, search1);
```

在屏幕空间按 `search1` 均匀推进时，对应到三维观察空间的深度**并不是线性变化的**，必须用倒数做**透视校正插值**才能算出当前像素处射线真正的观察空间深度（完整数学推导见文末[附录：屏幕空间步进的透视校正深度推导](#附录屏幕空间步进的透视校正深度推导)）。

当 `depth > 0 && depth < thickness`（射线刚好穿过场景表面且没超过厚度容差），标记 `hit0 = 1` 并退出第一阶段；否则把 `search0 = search1` 记作最新一次未命中位置继续往前走。

### 6. 第二阶段：二分查找精化

```glsl
// ...

search1 = search0 + ((search1 - search0) / 2);

steps *= hit0;

for (i = 0; i < steps; ++i) {
    frag = mix(startFrag.xy, endFrag.xy, search1);
    uv.xy = frag / texSize;
    positionTo = texture(positionTexture, uv.xy);

    viewDistance = (startView.y * endView.y) / mix(endView.y, startView.y, search1);
    depth        = viewDistance - positionTo.y;

    if (depth > 0 && depth < thickness) {
        hit1 = 1;
        search1 = search0 + ((search1 - search0) / 2);
    } else {
        float temp = search1;
        search1 = search1 + ((search1 - search0) / 2);
        search0 = temp;
    }
}

// ...
```

第一阶段结束后，如果根本没撞到（`hit0 == 0`），`steps *= hit0` 为 0，直接跳过第二阶段。如果撞到了，就把 `search1` 放到最后一次未命中 `search0` 与首次命中 `search1` 的中点：
- 命中了：标记 `hit1 = 1`，继续往 `search0` 方向缩一半（找更早的精确交点）；
- 没命中：把 `search0` 挪到当前未命中点，往后一半继续找。

### 7. 计算可见性权重（Visibility / 渐隐控制）

```glsl
// ...

float visibility =
      hit1
    * positionTo.w
    * (1 - max(dot(-unitPositionFrom, pivot), 0))
    * (1 - clamp(depth / thickness, 0, 1))
    * (1 - clamp(length(positionTo - positionFrom) / maxDistance, 0, 1))
    * (uv.x < 0 || uv.x > 1 ? 0 : 1)
    * (uv.y < 0 || uv.y > 1 ? 0 : 1);

visibility = clamp(visibility, 0, 1);

uv.ba = vec2(visibility);
fragColor = uv;
```

这一连串乘法把几种常见的 SSR 穿帮自然淡出掉：
1. **`hit1`**：第二阶段没命中则直接为 0。
2. **`positionTo.w`**：如果命中点位置纹理的 w 分量为 0（说明那里是天空/没有几何体），可见性为 0。
3. **`1 - max(dot(-unitPositionFrom, pivot), 0)`**：**防止反射射线射向相机方向时撞到物体背面**。射线越朝向相机（点积越接近 1），越可能撞到看不见的背面，可见性越趋近 0。
4. **`1 - clamp(depth / thickness, 0, 1)`**：交点深度误差越接近 `thickness` 上限，越不可信，平滑淡出。
5. **`1 - clamp(length(positionTo - positionFrom) / maxDistance, 0, 1)`**：反射点离起点越接近 `maxDistance`，逐渐淡出，避免突然截断。
6. **UV 越界判断**：射线飞出屏幕 `[0, 1]` 范围则归零。

最后把算出来的 `visibility` 塞进输出颜色的 `B` 和 `A` 通道，连同反射 `uv.xy` 一起输出。

---

## 高光贴图（Specular Map）

除了反射 UV，还需要知道哪些表面该反射、有多光滑。示例代码从材质高光属性生成一张高光贴图，RGB 存高光强度/颜色，Alpha 存归一化后的光泽度（Shininess）：

```glsl
// ...

#define MAX_SHININESS 127.75

uniform struct {
    vec3 specular;
    float shininess;
} p3d_Material;

out vec4 fragColor;

void main() {
    fragColor = vec4(
        p3d_Material.specular,
        clamp(p3d_Material.shininess / MAX_SHININESS, 0, 1)
    );
}
```

实际工程里也可以直接在美术贴图里画好遮罩和粗糙度：比如宝箱只有金属包边反光，就把包边画亮、木头画黑，从而只让金属部分出现反射。

---

## 场景颜色与反射颜色查询

先把不包含反射的原始场景颜色渲染到 `colorTexture`，然后拿着前面算出的反射 `uvTexture` 去查表取色，存成一张单独的反射颜色纹理：

```glsl
// ...

uniform sampler2D uvTexture;
uniform sampler2D colorTexture;

// ...

vec2 texSize  = textureSize(uvTexture, 0).xy;
vec2 texCoord = gl_FragCoord.xy / texSize;

vec4 uv    = texture(uvTexture, texCoord);
vec4 color = texture(colorTexture, uv.xy);

float alpha = clamp(uv.b, 0, 1);

fragColor = vec4(mix(vec3(0), color.rgb, alpha), alpha);
```

用 `uv.b` 里的 `visibility` 作为 Alpha，把有效反射色和黑色混在一起。

---

## 模糊反射颜色（Blurred Reflected Scene Colors）

对于不是绝对光滑镜面的材质（比如磨砂金属、略微粗糙的地砖），表面微观起伏会把反射糊开。这里像 SSAO 一样用盒式模糊（Box Blur）把刚才的反射颜色纹理糊出一张 `colorBlurTexture` 备用。

---

## 最终合成反射（Reflections）

最后读取**原始反射图**、**模糊反射图**和**高光贴图**三张纹理完成合成：

```glsl
// ...

uniform sampler2D colorTexture;
uniform sampler2D colorBlurTexture;
uniform sampler2D specularTexture;

// ...

vec4 specular  = texture(specularTexture, texCoord);
vec4 color     = texture(colorTexture, texCoord);
vec4 colorBlur = texture(colorBlurTexture, texCoord);

float specularAmount = dot(specular.rgb, vec3(1)) / 3;

if (specularAmount <= 0) { fragColor = vec4(0); return; }

float roughness = 1 - min(specular.a, 1);

fragColor = mix(color, colorBlur, roughness) * specularAmount;
```

- `specularAmount` 将 RGB 平均成灰度高光强度，决定这个像素能反射多少环境（为 0 则直接跳过）；
- `roughness = 1 - specular.a` 根据材质光滑度，在清晰反射 `color` 和模糊反射 `colorBlur` 之间插值：越粗糙越模糊，越光滑越像镜面；
- 最后乘以 `specularAmount` 输出，叠加回主场景颜色即可。

---

## 附录：屏幕空间步进的透视校正深度推导

### 1. 设定条件与符号定义

- **相机空间（View Space）**：设相机在原点，朝向 $+Z$ 轴（正深度）。空间中一点的齐次坐标为 $P_v = (x_v, y_v, z_v, 1)^T$，其中 $z_v > 0$。
- **相机与屏幕参数**：垂直视场角 $\theta$（FOV），宽高比 $a = \frac{W}{H}$；投影缩放系数 $f_x = \frac{1}{a\tan(\theta/2)}$、$f_y = \frac{1}{\tan(\theta/2)}$；屏幕分辨率为宽 $W$、高 $H$。
- **屏幕空间（像素坐标）**：$(p_x, p_y) \in [0, W] \times [0, H]$。

### 2. 相机空间 $\to$ 屏幕空间的通用变换

1. **相机空间 $\to$ 裁剪空间**（经透视投影矩阵 $M_{\text{proj}}$）：

$$P_c = M_{\text{proj}} P_v = \begin{pmatrix} f_x x_v \\ f_y y_v \\ A z_v + B \\ z_v \end{pmatrix}$$

其中齐次分量 $w_c = z_v$（$A, B$ 为近远裁剪面常数，与屏幕 $(x, y)$ 无关）。

2. **裁剪空间 $\to$ NDC 空间**（透视除法 $\div w_c$）：

$$x_{\text{ndc}} = f_x \frac{x_v}{z_v}, \qquad y_{\text{ndc}} = f_y \frac{y_v}{z_v}$$

3. **NDC 空间 $\to$ UV 空间 $\to$ 屏幕空间**（以未翻转 $Y$ 为例，翻转仅改变常数符号，不影响结论）：

$$u = \frac{1}{2} x_{\text{ndc}} + \frac{1}{2}, \qquad v = \frac{1}{2} y_{\text{ndc}} + \frac{1}{2}$$

乘以分辨率 $W, H$ 得到屏幕像素坐标：

$$p_x = u W = \underbrace{\left(\frac{W f_x}{2}\right)}_{\alpha_x} \frac{x_v}{z_v} + \underbrace{\frac{W}{2}}_{\beta_x}, \qquad p_y = v H = \underbrace{\left(\frac{H f_y}{2}\right)}_{\alpha_y} \frac{y_v}{z_v} + \underbrace{\frac{H}{2}}_{\beta_y}$$

其中 $\alpha_x, \beta_x, \alpha_y, \beta_y$ 均为相机与分辨率决定的**常量**。

### 3. 证明屏幕等距步进时 $1/z$ 呈线性变化

当屏幕 $X$ 方向移动 $\Delta p_x$ 像素时，由 $p_x = \alpha_x \frac{x}{z} + \beta_x$ 可知：

$$\Delta p_x = \alpha_x \left(\frac{x'}{z'} - \frac{x}{z}\right)$$

仅靠投影公式本身无法求出 $z'$（$(x', z')$ 有两个未知数），必须代入**点在 3D 射线上**的约束。在 3D 相机空间中，射线是一条直线，其 $X\text{-}Z$ 关系满足线性方程（斜率 $k$、截距 $b$ 均为该射线的固定常数）：

$$x = k z + b \implies \frac{x}{z} = k + \frac{b}{z}$$

代入 $\Delta p_x$ 式子，常数 $k$ 消去：

$$\Delta p_x = \alpha_x b \left(\frac{1}{z'} - \frac{1}{z}\right) \implies \Delta\left(\frac{1}{z}\right) = \frac{1}{z'} - \frac{1}{z} = \frac{1}{\alpha_x b} \cdot \Delta p_x$$

接下来用已知的射线起点 $P_0(x_0, z_0)$ 和终点 $P_1(x_1, z_1)$ 消去 $\alpha_x$ 与 $b$：

1. 将起止点代入 $\frac{x}{z} = k + \frac{b}{z}$ 并相减，消去 $k$：

$$\frac{x_1}{z_1} - \frac{x_0}{z_0} = b\left(\frac{1}{z_1} - \frac{1}{z_0}\right)$$

2. 两边同乘 $\alpha_x$ 并配平 $\beta_x$，凑出屏幕坐标差 $p_{x,1} - p_{x,0}$：

$$\left(\alpha_x \frac{x_1}{z_1} + \beta_x\right) - \left(\alpha_x \frac{x_0}{z_0} + \beta_x\right) = \alpha_x b\left(\frac{1}{z_1} - \frac{1}{z_0}\right)$$

$$p_{x,1} - p_{x,0} = \alpha_x b\left(\frac{1}{z_1} - \frac{1}{z_0}\right) \implies \frac{1}{\alpha_x b} = \frac{\frac{1}{z_1} - \frac{1}{z_0}}{p_{x,1} - p_{x,0}}$$

3. 代回 $\Delta(1/z)$ 公式（若 $Y$ 轴跨度更大，将 $x$ 换为 $y$ 完全同理）：

$$\Delta\left(\frac{1}{z}\right) = \frac{\frac{1}{z_1} - \frac{1}{z_0}}{p_{x,1} - p_{x,0}} \cdot \Delta p_x$$

4. 将整条屏幕线段均匀分成 $\text{totalSteps}$ 步（逐像素步进时 $\text{totalSteps} = \max(|p_{x,1}-p_{x,0}|, |p_{y,1}-p_{y,0}|)$），每步 $X$ 方向前进 $\Delta p_x = \frac{p_{x,1} - p_{x,0}}{\text{totalSteps}}$，上下约掉 $p_{x,1} - p_{x,0}$：

$$\Delta\left(\frac{1}{z}\right) = \frac{\frac{1}{z_1} - \frac{1}{z_0}}{\text{totalSteps}}$$

所有相机参数（$\alpha_x, \beta_x$）与直线参数（$k, b$）全部消去，结论**与 FOV、宽高比、屏幕分辨率无关**。

### 4. 两种等价代码写法

**写法 A：DDA 累加写法（每步恒定偏移 $\Delta(1/z)$）**

```hlsl
float totalSteps = max(abs(endFrag.x - startFrag.x), abs(endFrag.y - startFrag.y));
float2 increment = (endFrag - startFrag) / totalSteps;

float invZ    = 1.0 / startZ;
float invZEnd = 1.0 / endZ;
float dInvZ   = (invZEnd - invZ) / totalSteps;

// 循环中每步：
frag += increment;
invZ += dInvZ;
float z_ray = 1.0 / invZ;
```

**写法 B：屏幕进度插值写法（Lettier 原文写法）**

设当前走了总步数的比例 $t = \frac{k}{\text{totalSteps}} \in [0, 1]$（即原文中的 `search1`），累加 $k$ 次 $\Delta(1/z)$ 等价于线性插值：

$$\frac{1}{z_{\text{ray}}(t)} = \frac{1}{z_0} + t\left(\frac{1}{z_1} - \frac{1}{z_0}\right) = (1 - t)\frac{1}{z_0} + t\frac{1}{z_1}$$

通分取倒数即得原文中的表达式：

$$z_{\text{ray}}(t) = \frac{1}{\frac{1-t}{z_0} + \frac{t}{z_1}} = \frac{z_0 \cdot z_1}{(1-t)z_1 + t z_0} = \frac{z_0 \cdot z_1}{\mathrm{mix}(z_1, z_0, t)}$$

