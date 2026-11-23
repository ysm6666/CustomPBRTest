# 次表面散射（SSS）：从物理理论到 Unity URP 工程实现

玉石、大理石、蜡烛、牛奶、皮肤——这些半透明材质看起来温润柔和，原因在于光线没有在表面“一碰就弹走”，而是先钻进物体内部，经历多次碰撞后，再从附近的另一个位置射出来。

这篇笔记是一份完整的回顾脉络：从最基础的物理现象出发，依次走过 **Participating Media → BSSRDF → Normalized Diffusion → 重要性采样**，最后直接落到当前 Unity URP 工程中的每一个 Pass 与 Shader 实现上。

---

## 一、从表面散射到次表面散射

### 1. 为什么 BSDF 不够用了

传统 PBR 使用 **BSDF（双向散射分布函数）** 描述表面光照。它隐含了一个前提：**光线从哪里进，就从哪里出**。因此，屏幕上一个点有多亮，只取决于这个点本身的法线、材质属性和入射光。

但对半透明材质来说（如下图 b），光线会先折射进物体内部，在介质里经过成百上千次散射，再从另一个表面位置 $p_o$ 离开。这带来两个直接结果：

1. **入射点 $p_i$ 与出射点 $p_o$ 不再是同一个点**；
2. 某一点的亮度不再只看自己，而是取决于**周围表面收到了多少光、物体是什么形状、有多厚**。

![表面散射与次表面散射 (a)(b)](sss文章截图/文章1图片/2.png)

### 2. 最精确的物理描述：Participating Media

如果要从物理第一性原理出发去模拟这种现象，最精确的做法是直接在物体内部空间求解 **Participating Media（参与介质）** 的辐射传输方程。

介质对光线的作用用两个物理系数描述：
- **吸收系数 $\sigma_a$**：单位长度内光子被介质吸收掉的概率；
- **散射系数 $\sigma_s$**：单位长度内光子撞上微粒并改变传播方向的概率。各向同性介质中，当前光线因碰撞而**向外散走**，与其他方向光线撞上微粒而**散进**当前方向，用的是同一个 $\sigma_s$。

两者相加称为**衰减系数** $\sigma_t = \sigma_a + \sigma_s$。光在介质中每走过一小段距离 $dt$，辐射度的变化满足：

$$
\frac{\partial}{\partial t} L_o(p,\omega) = -\sigma_t(p,\omega) L_i(p,-\omega) + \sigma_s(p,\omega) \int_{\mathcal{S}^2} \mathrm{phase}(p,-\omega',\omega)\, L_i(p,\omega')\, d\omega'
$$

右边第一项表示“边走边被吸收和散走而减少”，第二项表示“其他所有方向的光按同一碰撞率 $\sigma_s$ 碰撞后，经**相函数 $\mathrm{phase}$**（微粒版的 BRDF，描述散射后落向各方向的概率分布）偏转进当前方向而增加”。因为不同颜色的光吸收、散射能力不同，**RGB 三个通道各自都有一套独立的 $\sigma_a$ 和 $\sigma_s$**。

![吸收与散射](sss文章截图/文章1图片/3.jpg)

用体积路径追踪（Volumetric Path Tracing）直接求解这个方程可以得到无偏的参考结果，但对于牛奶、皮肤、浑浊玉石这类**散射极强、吸收很弱**的材质，一条光线往往要在内部弹射上千次才耗尽能量，渲染速度极慢，根本无法用于实时渲染。

---

## 二、BSSRDF：把内部千百次散射打包成一个函数

既然追踪每条内部路径太慢，**BSSRDF（双向表面散射反射分布函数）** 换了一个思路：不再模拟光在内部怎么弯弯绕绕，而是把问题打包成“光从表面 $p_i$ 方向 $\omega_i$ 进去，有多少能从表面 $p_o$ 方向 $\omega_o$ 出来”。

![BSSRDF 定义示意](sss文章截图/文章1图片/5.png)

与只在单个点半球积分的 BRDF 不同，BSSRDF 需要先对入口的入射方向做半球积分，再把整个物体表面 $\mathcal{A}$ 上所有入口点的贡献加起来，构成一个嵌套积分：

$$
L_o(p_o,\omega_o) = \int_{\mathcal{A}} \int_{\Omega_i} S(p_o,\omega_o,p_i,\omega_i)\, L_i(p_i,\omega_i)\, |\cos\theta_i|\, d\omega_i\, dA_i
$$

为了能算得动，Jensen 等人（2001）将 BSSRDF 近似拆成**进、传、出**三步：

$$
S(p_o,\omega_o,p_i,\omega_i) \approx \frac{1}{\pi}\, F_t(\eta_o,\omega_o)\, R_d(\|p_i - p_o\|)\, F_t(\eta_i,\omega_i)
$$

- $F_t(\eta_i,\omega_i)$ 和 $F_t(\eta_o,\omega_o)$：光线入射和出射材质表面时的折射菲涅尔透射项；
- $\frac{1}{\pi}$：假设内部充分散射后出射方向均匀（Lambertian），归一化半球积分；
- **$R_d(r)$（扩散剖面）**：整个模型的核心。它把“内部成千上万次散射后还剩多少能量”，简化成一个只与入口、出口欧氏距离 $r = \|p_i - p_o\|$ 有关的标量函数。

### BSSRDF 的四个假设与代价

能把复杂的三维传输简化成只看距离 $r$，背后依赖四个理想假设把多余变量逐一消掉：
- **内部介质均匀**：消除绝对位置差异，只看相对位移 $p_i - p_o$；
- **物体是平坦平面 + 尺寸和厚度无限大**：消除曲率、边缘与厚度逃逸，几何上在平面内各向对称；
- **光线垂直入射**：消除斜射带来的椭圆拖尾，整套系统绕法线完全旋转对称，最终只剩单一标量 $r = \|p_i - p_o\|$。

正因为假设“厚度无限”，当模型遇到**薄部位**（如耳朵、鼻翼、薄玉雕边缘）时，BSSRDF 算出来会比真实的 Participating Media 明显偏暗，也无法表现内部焦散或表面下的遮挡物（下图中左为 BSSRDF，右为无偏体积模拟）。**这个“薄处失真”问题，也是后面我们在 Unity 工程里专门补上背面透射与 `AutoThick` 的直接原因。**

![BSSRDF 与 Participating Media 渲染对比](sss文章截图/文章1图片/7.jpg)

---

## 三、Normalized Diffusion：更简单、更准、自带解析 CDF

早期确定 $R_d(r)$ 的主流做法是求解扩散方程（即 **Dipole** 模型），但 Dipole 存在两个工程痛点：
1. 它要求输入吸收/散射系数 $\sigma_a, \sigma_s$，美术很难从颜色和透光感反推出这些非线性物理系数；
2. 它只算了多次散射，单次散射还得另行处理。

2015 年 Pixar 提出的 **Burley Normalized Diffusion** 绕开了繁琐的物理反解，直接给出了一条只含两个指数项的经验剖面，不仅比传统 Dipole 更贴近蒙特卡洛真值，还**默认包含了单次与多次散射**：

$$
R(r) = \frac{e^{-r/d} + e^{-r/(3d)}}{8\pi d r}, \qquad R_d(r) = \rho\, R(r)
$$

其中 $\rho$ 是表面漫反射反照率（Albedo），$d > 0$ 是控制扩散尺度的长度参数（单位为 **mm**）。下面五只兔子展示了固定 $\rho$、逐步增大散射距离时，材质从硬朗漫反射过渡到温润半透明的效果：

![五只兔子，平均散射距离由小变大](sss文章截图/文章1图片/10.jpg)

这条公式能顺利落地到实时渲染，靠的是三个极好用的数学性质：

1. **面积积分恒等于 1（Normalized）**：
   把以入射点为圆心的所有圆环贡献（圆环面积 $2\pi r\, dr$）加起来：
   $$
   \int_0^\infty R(r)\, 2\pi r\, dr = \frac{1}{4d} \int_0^\infty \left(e^{-r/d} + e^{-r/(3d)}\right) dr = \frac{d + 3d}{4d} = 1
   $$
   这意味着**调整散射距离 $d$ 只改变光扩散的宽度，不会改变总体亮度**；颜色 $\rho$ 负责“亮度和色调”，$d$ 负责“能渗多远”，两者彻底解耦。
2. **分通道参数直观可控**：
   RGB 三通道可以使用不同的 $d_R, d_G, d_B$。在皮肤或玉石中，把某通道的 $d$ 调大（例如皮肤红光 $d_R$ 更大），该颜色就会传播到更远的邻域，在明暗交界处自然形成色散般的暖红/翠绿过渡。
3. **累积分布函数（CDF）极其简洁**：
   把半径从 $0$ 积到 $r$，直接得到：
   $$
   \mathrm{CDF}(r) = \int_0^r R(t)\, 2\pi t\, dt = 1 - \frac{1}{4}e^{-r/d} - \frac{3}{4}e^{-r/(3d)}
   $$
   后面工程代码里的**重要性采样半径反解**和**透射厚度衰减公式**，都直接来自这一条 $\mathrm{CDF}(r)$。

---

## 四、从 BSSRDF 积分到实时 URP 管线

有了扩散剖面 $R(r)$，离实际写出代码还差两道桥梁：**怎么把双层积分拆成屏幕可算的形式**，以及**怎么用有限个采样点逼近这个积分**。

### 1. 先把双层积分拆成“光照 + 空间滤波”

把第二节的 $S$ 近似式（其中 $R_d(r) = \rho\, R(r)$）代回 BSSRDF 双层积分：

$$
L_o(p_o,\omega_o) \approx \int_{\mathcal{A}} \int_{\Omega_i} \frac{1}{\pi}\, F_t(\eta_o,\omega_o)\, \rho\, R(r)\, F_t(\eta_i,\omega_i)\, L_i(p_i,\omega_i)\, |\cos\theta_i|\, d\omega_i\, dA_i
$$

观察内层对入射方向 $\omega_i$ 的积分：只要入口 $p_i$ 和出口 $p_o$ 确定，距离 $r$、扩散剖面 $R(r)$、反照率 $\rho$ 与出射菲涅尔 $F_t(\eta_o,\omega_o)$ 都与 $\omega_i$ 无关，可以全部提到内层积分外面：

$$
L_o(p_o,\omega_o) \approx F_t(\eta_o,\omega_o) \int_{\mathcal{A}} \rho\, R(r)\, \underbrace{\left[\frac{1}{\pi} \int_{\Omega_i} F_t(\eta_i,\omega_i)\, L_i(p_i,\omega_i)\, |\cos\theta_i|\, d\omega_i\right]}_{D_L(p_i)} dA_i
$$

大括号里这一项只看入口点 $p_i$ 自己收到了哪些方向的光——它就是普通表面着色算出来的漫反射光照，记作 $D_L(p_i)$。实时管线中把出射菲涅尔并入漫反射近似（略去外层的 $F_t(\eta_o,\omega_o)$），原来的双层积分就干净地简化成了单层面积积分：

$$
L_o(p_o) \approx \int_{\mathcal{A}} \rho\, R(\|p_i - p_o\|)\, D_L(p_i)\, dA_i
$$

也就是说，实时渲染天然可以拆成两件事：**先把每个像素的漫反射光照 $D_L$ 算出来存好，再围绕每个点对邻域做面积加权滤波。**

### 2. 怎么算这个面积积分：蒙特卡洛 $\to$ 选 PDF $\to$ 求 CDF

Shader 没法对无穷多小块面积 $dA_i$ 求和，只能随机挑 $N$ 个样本点估算平均值，这就是**蒙特卡洛积分**：

$$
\int_{\mathcal{A}} f(p)\, dA \approx \frac{1}{N} \sum_{k=1}^{N} \frac{f(p_k)}{p_{\text{area}}(p_k)}
$$

其中 $p_{\text{area}}(p_k)$ 是抽中该样本的概率密度函数（PDF），除以它是为了把多抽样区域的权重按比例缩回来，保持总估值无偏。

这里就遇到核心问题：**选什么样的抽样分布 $p_{\text{area}}$ 才好？**
- 如果在圆盘里**均匀撒点**（所有位置概率一样），由于 Burley 的 $R(r)$ 在中心极高、外圈几乎为 0，大量样本都会浪费在没贡献的外圈，中心反而采样稀疏、噪点很大。
- 观察蒙特卡洛分式 $\dfrac{\rho\, R(r)\, D_L}{p_{\text{area}}}$：如果让抽样概率 $p_{\text{area}}$ **刚好与 $R(r)$ 成正比**（近密远疏），样本就会自动集中在最关键的近处，分子分母里的 $R(r)$ 也能彼此抵消，这就是**重要性采样**。
- 而概率密度要求总积分为 1，前面刚证明过 $\int_0^\infty R(r)\, 2\pi r\, dr = 1$——**$R(r)$ 天然已经归一化**，不用再凑近似分布，直接令角度 $\theta \in [0, 2\pi)$ 均匀分布、半径概率密度为 $\mathrm{pdf}(r) = 2\pi r\, R(r)$，

最后，Shader 手头只有均匀分布在 $[0, 1]$ 里的数（比如循环划分的 $u = \frac{i+0.5}{N}$），不能直接吐出近密远疏的半径 $r$。把 $\mathrm{pdf}(r)$ 从 $0$ 积到 $r$ 就得到了单调递增的 **$\mathrm{CDF}(r)$**（正好横跨 $[0, 1]$），反解 $r = \mathrm{CDF}^{-1}(u)$ 就能把均匀的 $u$ 映射成按 $\mathrm{pdf}(r)$ 分布的采样半径 $r$。

### 3. 从离线三维采样转入实时 URP 屏幕空间

在离线路径追踪中（如下图），算法会按上述 $\mathrm{CDF}^{-1}$ 在圆盘上抽一个半径 $r$，再沿法线、切线、副法线多个轴向三维网格投射射线来寻找表面的入口点 $p_i$。

![BSSRDF 重要性采样](sss文章截图/文章1图片/11.png)

但在 Unity URP 实时管线里，着色时**没有全局几何求交能力**，因此用屏幕缓冲替代三维表面：先把漫反射光照 $D_L$ 渲染到渲染纹理 `_SSSDiffuseRT`，再在全屏后处理 Pass 里利用屏幕深度图做重要性采样滤波，最后叠回表面高光。

当前工程的整体数据流如下（由 `Assets/SSS-TEST/Script/SSSRenderFeature.cs` 在 `BeforeRenderingOpaques` 阶段统一调度）：

```text
[0. 可选：SSSLightDepth Pass] (开启 AutoThick 时)
    主方向光正交视角渲染最近入口深度 ──────────────▶ _DepthLSRT (1024×1024 RFloat)
        │
        ▼
[1. SSSDiffuse Pass] (SSSLit.shader)
    漫反射 + SH 环境光 + 背面透射，乘以 √albedo ───▶ _SSSDiffuseRT
    输出各通道散射距离 d = ScatterColor × Dist ────▶ _ParamRT (rgb=d, a=1作遮罩)
    独立深度测试与写入 (ZWrite On) ─────────────────▶ _DepthRT
        │
        ▼
[2. SSSFilter Pass] (SSSFilter.shader)
    全屏 Blit：结合 _CameraDepthTexture 与 _ParamRT
    执行 Burley 逆 CDF 重要性采样 + 深度距离修正 ───▶ _FilterRT
        │
        ▼
[3. ForwardSpecularOnly Pass] (SSSLit.shader / UniversalForward)
    采样 _FilterRT × √albedo，叠加直接高光与环境反射 ─▶ 最终屏幕输出
```

---

## 五、逐 Pass 拆解当前工程实现

### 1. `SSSDiffuse`：分离漫反射与高光（`SSSLit.shader`）

表面镜面高光发生在最外层界面，不参与次表面模糊，因此材质被拆成 `SSSDiffuse` 和 `ForwardSpecularOnly` 两个 Pass：

- **Albedo 为什么要拆成 $\sqrt{\text{albedo}}$ 两次乘？**
  - 如果模糊前全乘 `albedo`（Pre-scatter），皮肤纹理上的雀斑、毛孔会被模糊糊掉；
  - 如果模糊前不乘、只到最后乘（Post-scatter），细节锐利，但贴图本身的颜色（如红唇向四周渗色）不会传播。
  - 工程上折中为：`SSSDiffuse` 写入时乘 $\sqrt{\text{albedo}}$，滤波完在 `ForwardSpecularOnly` 再乘一次 $\sqrt{\text{albedo}}$。纯色区域两者相乘仍为 `albedo`，有纹理变化时既保留细节又带出轻微色渗。
- **为什么 `SSSDiffuse` 必须开 `ZWrite On`？**
  这个 Pass 渲染到单独创建并清空的 `_DepthRT`。若不写深度，模型背面或被遮挡层的片元就会直接覆盖前面的漫反射颜色，导致滤波阶段读到错配的深层亮斑，画面出现类似半透明穿帮的内部轮廓。开启 `ZWrite On` + `ZTest LEqual` 才能确保只记录最前端可见表面的光照。

> **实现小贴士**：当前 `ForwardSpecularOnly` Pass 中调用 `InitializeBRDFData` 时将金属度固定传了 `0.0`，而 `SSSDiffuse` 读取了面板属性 `_Metallic`。制作皮肤、玉石等非金属 SSS 材质时，把 `_Metallic` 设为 `0` 即可保证两处能量分配一致。

---

### 2. `SSSFilter`：屏幕空间 Burley 重要性采样（`SSSFilter.shader`）

原文章提到 $\mathrm{CDF}^{-1}$ 没有解析式、建议用预计算查表；**而在当前工程的 `SSSFilter.shader` 中，通过直接求解三次方程，做到了全解析反解，连查表纹理都省了。** 整个滤波 Fragment 按顺序做了四件事：

#### （1）世界单位（mm）与屏幕像素的换算
C# 端 `SSSRenderFeature.cs` 根据透视投影矩阵算出屏幕空间尺度的缩放系数：
$$
\_\text{SSSParams.x} = \frac{2}{P_{00} \cdot \text{width}}
$$
Shader 里将其乘以当前像素的线性眼空间深度 `eyeDepth`，就得到该深度下每像素对应的物理米数 `meterPerPixel`，进而换算出 `pixelPerMm`。物体离相机越近，同样 $5\,\text{mm}$ 的散射距离在屏幕上占的像素越多，物理尺寸始终一致。

#### （2）动态样本数预算
取像素 RGB 三通道中最大的散射距离 $d_{\max} = \max(d_R, d_G, d_B)$。代回 $\mathrm{CDF}(r)$ 可以算出，当 $r = 16.56\, d_{\max}$ 时累积概率已经达到约 $99.7\%$。代码以此估算覆盖的屏幕圆盘像素面积，除以 `_PixelNumPerSample` 并以 `MaxFilterSampleNum` 封顶，得到当前像素的实际采样次数 `sampleCount`。

#### （3）解析逆 CDF + 黄金角螺旋撒点
循环 `i = 0 .. sampleCount - 1`，采用分层采样：
- 令目标概率 `cdf_val = (i + 0.5) / sampleCount`，传给 `resolveCDF(cdf_val, d_max, r, rcpPdf)`；
- 令 $v = 1 - \mathrm{CDF}(r)$、$y = e^{-r/(3d)}$，原累积分布公式直接化为关于 $y$ 的三次方程：
  $$
  y^3 + 3y - 4v = 0
  $$
  `resolveCDF` 利用卡尔达诺公式直接解出 $y$，从而得到当前样本的采样半径 $r = -3 d_{\max} \ln y$ 和对应概率密度的倒数 `rcpPdf`；
- 角度使用 `phase + i * GOLDEN_ANGLE`（每像素加上伪随机初始相位 `phase`），形成低差异的黄金角螺旋分布（Vogel Disk），大幅减少样本少时的环形条纹。

> 因为所有通道共用按 $d_{\max}$ 采出来的同一组坐标，三个颜色通道只需做一次纹理采样，再各自按自己的 $d_R, d_G, d_B$ 计算权重即可。

#### （4）双边遮罩、3D 深度距离修正与归一化
采回邻域样本后，按三步合成最终像素：
1. **SSS 遮罩跳过**：若样本的 `_ParamRT.a <= 0`（背景或非 SSS 物体），直接 `continue`，防止非散射物体把颜色渗进皮肤。
2. **深度差还原 3D 距离**：屏幕上紧挨着的两个像素，在三维空间里可能前后差很远（比如鼻翼与背景脸颊）。代码把屏幕距离 $r$ 与深度差 $\Delta z_{\text{mm}}$ 合成三维近似距离：
   $$
   \text{distance} = \sqrt{(\Delta z_{\text{mm}})^2 + r^2}
   $$
   深度落差越大，距离瞬间拉长，权重随之衰减，避免跨几何边缘漏光。
3. **重算权重并归一化**：用三维距离和本像素的 $\mathbf{d}_{\text{rgb}}$ 计算 `w = getBurley_R(distance, scatter_d.rgb) * rcpPdf`（代码中巧妙地同时省去了 `getBurley_R` 分母的 $r$ 和 `rcpPdf` 分子的 $r$，平地上精确对消且天然避免 $r=0$ 除零）。最后除以有效权重总和 `filterColor / totalWeight`，保证样本被边界或遮罩剔除后纯色区域亮度依然守恒。

---

### 3. 补上 BSSRDF 的短板：背面透射与 `AutoThick`（`SSSLit.shader` + `SSSRenderFeature.cs`）

回到第二节留下的伏笔：BSSRDF 默认物体**无限厚**，所以薄处（耳朵、薄玉石、手指）迎着逆光时算不出透光感。当前工程在 `SSSDiffuse` Pass 里用两个模块补上了这块短板：

#### （1）透射衰减直接复用 Burley CDF 尾巴
如果光线从物体背面穿透厚度 $t$（mm）到达正面，还有多少能量没被散射/吸收掉？这在物理意义上恰好就是“传播距离超过 $t$ 的剩余比例”，即 $1 - \mathrm{CDF}(t)$：

$$
T(t) = 0.25\, e^{-t/d} + 0.75\, e^{-t/(3d)}
$$

代码用背面朝向主方向光的余弦 $\max(0, -N \cdot L)$ 乘以衰减因子 $T(t)$、主光颜色及 `_TransmissionTint`，直接累加到 `SSSDiffuse` 的输出中，让透射出来的背光也一起经过 `SSSFilter` 的柔和散射。

#### （2）厚度 $t$ 的两种来源：贴图 vs `AutoThick`
- **手动厚度贴图**：默认读取 `_ThicknessMap.r * _ThicknessScale`。
- **自动测厚（`AutoThick`）**：开启 `SSSRenderFeature` 上的 `AutoThick` 后，渲染管线会在 `SSSDiffuse` 之前先执行一次 `RenderLightDepth`：
  1. 在场景中收集所有带有 `SSSLightDepth` Pass 的不透明渲染器（**不使用相机视锥剔除**，因为挡住背光的“入口面”可能在相机视野之外）；
  2. 从**主方向光视角**构建正交投影，把光打到的**最近入口表面深度**渲染进一张 1024×1024 的 `RFloat` 纹理 `_DepthLSRT`；
  3. 回到 `SSSDiffuse` 着色时，把当前片元的世界坐标变换到光源空间，算出自身深度 `receiverDepth`，减去采样到的入口深度 `entryDepth`，乘 1000 换算为毫米：
     $$
     t = \max(0,\, \text{receiverDepth} - \text{entryDepth}) \times 1000
     $$
  4. 若当前像素超出光源包围盒或深度无效，自动回退使用 `_ThicknessMap`。

> **使用边界**：`AutoThick` 基于主方向光的单层最近深度图，因此目前**仅对主方向光有效**；对于沿光线方向有多段空气间隙的重叠结构（如耳朵透光后又隔着空气遮挡脸颊），单层深度图无法区分中间的空气段。

---

## 六、工程文件与参数速查

| 阶段 / 文件 | 负责内容 | 关键属性与 Shader 变量 |
|---|---|---|
| `Assets/SSS-TEST/Script/SSSRenderFeature.cs` | 管线调度：分配 RT、开关 `_SSS_AUTO_THICK`、渲染光源深度、执行滤波 Blit | `MaxFilterSampleNum`、`pixelNumPerSample`、`AutoThick`、`_SSSParams` |
| `Assets/SSS-TEST/SSSShaderLibrary/SSSLit.shader` (`SSSLightDepth`) | 从主方向光正交视角记录最近入口深度 | `_SSSLightVP`、`_SSSLightView` → 写入 `_DepthLSRT` |
| `Assets/SSS-TEST/SSSShaderLibrary/SSSLit.shader` (`SSSDiffuse`) | 算直接漫反射、SH 环境光、背光透射并输出 MRT（`ZWrite On`） | `_ScatterColor`、`_ScatterDistance`、`_ThicknessMap` / `_DepthLSRT`、`_TransmissionTint` → `_SSSDiffuseRT`、`_ParamRT` |
| `Assets/SSS-TEST/SSSShaderLibrary/SSSFilter.shader` | 全屏 Burley 解析逆 CDF 重要性采样 + 黄金角 + 深度 3D 距离修正与归一化 | `MAX_FILTER_RADIUS_MUTI_NUM (16.56)`、`GOLDEN_ANGLE`、`resolveCDF`、`getBurley_R` → `_FilterRT` |
| `Assets/SSS-TEST/SSSShaderLibrary/SSSLit.shader` (`ForwardSpecularOnly`) | 采样 `_FilterRT * sqrt(albedo)`，叠加直接高光与环境镜面反射 | `_Smoothness`、`_FilterRT`（当前此 Pass 金属度写死 `0.0`，建议材质 `_Metallic = 0`） |
