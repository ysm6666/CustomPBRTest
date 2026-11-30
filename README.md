# Unity URP 自定义渲染实践（PBR / SSS / SSAO / SSR）

基于 Universal Render Pipeline（URP）的渲染实践，涵盖**自定义 PBR 与 IBL**、**屏幕空间次表面散射（SSS）与透射**、**屏幕空间环境光遮蔽（SSAO）**与**屏幕空间反射（SSR）**，分别提供实现代码、效果说明与学习文档。

- [PBR 与 IBL](#pbr)：[效果](#pbr-preview) · [原理与功能](#pbr-features) · [实现结构](#pbr-structure) · [使用](#pbr-usage) · [学习文档](#pbr-docs)
- [SSS 与透射](#sss)：[效果](#sss-preview) · [原理与功能](#sss-features) · [实现结构](#sss-structure) · [使用](#sss-usage) · [学习文档](#sss-docs)
- [SSAO 环境光遮蔽](#ssao)：[原理与功能](#ssao-features) · [实现结构](#ssao-structure) · [使用](#ssao-usage) · [学习文档](#ssao-docs)
- [SSR 屏幕空间反射](#ssr)：[原理与功能](#ssr-features) · [实现结构](#ssr-structure) · [使用](#ssr-usage) · [学习文档](#ssr-docs)
- [运行环境](#environment)

<a id="pbr"></a>
## PBR 与 IBL

从零手写、不依赖 Unity 内置 Lit Shader 的 PBR 实现，对比自定义 `MyPBR` 与 Unity 内置 PBR 材质。

<a id="pbr-preview"></a>
### 效果预览

![PBR IBL Demo](Assets/PBR/Doc/Images/pbr_ibl_demo_1.png)

左边球体为自定义 `MyPBR` 材质（Smoothness = 0.5，Metallic = 1），右边球体为 Unity 内置 PBR 材质，环境光照均来自同一张 HDRI（IBL）。

<a id="pbr-features"></a>
### 原理与功能

- **直接光照**：Cook-Torrance 微表面 BRDF，包含 GGX 法线分布（NDF）、Smith 几何遮蔽项（G）、Schlick Fresnel 近似（F）；采用金属度 / 粗糙度工作流。
- **间接漫反射**：支持暴力半球积分烘焙 Irradiance Cubemap，以及球谐函数（SH）投影 / 重构。SH 使用 9 个系数 × RGB 表达低频光照，运行时无需采样环境贴图。
- **间接镜面反射**：GGX 重要性采样预滤波环境贴图，按粗糙度分 mip；配合 BRDF LUT（`SpecularLut`）实现 Split-Sum 近似，运行时计算 `环境色 × (F0 × A + B)`。
- **编辑器工具**：`Tools/Capture Cubemap` 捕获环境；`Tools/IBLBaker` 烘焙 Irradiance Map、Prefiltered Specular Map 与 BRDF LUT；`SHBaker` 烘焙 9 个球谐系数 × RGB（不是 9 阶）。

<a id="pbr-structure"></a>
### 实现结构

```text
Assets/PBR/
├── MyPBR.shader                 自定义 PBR Shader（对比材质见 std.mat）
├── PBRLibrary/
│   ├── PBRMainLighting.hlsl     直接光 Cook-Torrance BRDF
│   ├── PBRIndirectLighting.hlsl 间接光：SH 重构 + 预滤波镜面反射 + BRDF LUT
│   └── IBLBakerCS.compute       IBL 烘焙用 Compute Shader
├── Script/
│   ├── IBLBaker.cs              IBL 烘焙工具窗口
│   ├── SHBaker.cs               球谐系数烘焙
│   └── CubemapCaptureWindow.cs  Cubemap 捕获工具
├── Textures/                   HDRI 与烘焙产物
└── Doc/                        原理推导与实现笔记
```

<a id="pbr-usage"></a>
### 使用流程

1. 将 HDRI 用于场景 Skybox，按需通过 `Tools/Capture Cubemap` 捕获 Cubemap。
2. 打开 `Tools/IBLBaker`，依次烘焙 Irradiance Map、Prefiltered Specular Map、BRDF LUT，并配置到自定义材质。
3. 如果使用球谐方案代替 Irradiance Map 采样，运行 `SHBaker` 烘焙 9 个球谐系数 × RGB，并在自定义 Shader 中配置使用。

<a id="pbr-docs"></a>
### 学习文档

| 文档 | 内容 |
| --- | --- |
| [PBR 核心指南](Assets/PBR/Doc/PBR_Reference.md) | Cook-Torrance BRDF 推导 |
| [IBL 间接漫反射](Assets/PBR/Doc/IBL_Reference.md) | 暴力烘焙与球谐投影，含数学推导 |
| [球谐函数原理](Assets/PBR/Doc/SphericalHarmonics_Reference.md) | 正交性、卷积定理、Light Probe 与局限性 |
| [预滤波环境贴图](Assets/PBR/Doc/IBL_Specular_Prefilter_Derivation.md) | 从渲染方程到代码 |
| [环境 BRDF](Assets/PBR/Doc/IBL_Specular_EnvBRDF_Derivation.md) | Split-Sum 第二项：从积分到 `F0*A+B` |
| [Compute Shader](Assets/PBR/Doc/ComputeShader_Reference.md) | 核心机制与 IBL 实践 |
| [IBL 抗走样](Assets/PBR/Doc/Aliasing_Reference.md) | 摩尔纹与立体角预滤波 |

<a id="sss"></a>
## SSS 与透射

基于 Burley Normalized Diffusion 的屏幕空间次表面散射，结合厚度贴图或 AutoThick 自动厚度估计实现背光透射，高光单独合成。

<a id="sss-preview"></a>
### 效果预览

**兔子模型对比（2026-11-05）**

![SSS 兔子模型对比：后侧视角](Assets/SSS-TEST/Doc/Images/sss_bunny_20261105_143415.png)

后侧视角：左侧为开启 AutoThick 的自定义 `SSS/SSSLit` 材质，右侧为 Unity URP 标准 Lit 材质。可对比耳部透光与身体明暗过渡。

![SSS 兔子模型对比：前侧视角](Assets/SSS-TEST/Doc/Images/sss_bunny_20261105_143325.png)

前侧视角：左侧为 Unity URP 标准 Lit 材质，右侧为开启 AutoThick 的自定义 `SSS/SSSLit` 材质。可对比表面高光、细节与整体光照表现。

两种材质的金属度、粗糙度设置相同；两张图中的 SSS 材质均开启 AutoThick（自动厚度估计）。截图用于效果对比，不代表物理精度验证。

**球体材质对比**

![SSS Demo](Assets/SSS-TEST/Doc/Images/sss_demo_1.png)

左边球体为 Unity 内置 Lit 材质，右边球体为自定义 `SSS/SSSLit` 材质。两者基础颜色相同；右边的光照经过次表面散射后，明暗交界更柔和，暗部透出红色，整体更“通透”。

<a id="sss-features"></a>
### 原理与功能

光线进入皮肤、玉石等材质后会在内部散射再射出。本实现将 BSSRDF 积分近似为屏幕空间邻域光照的加权滤波，详细推导见学习文档。

- **扩散剖面**：Burley Normalized Diffusion，$R(r) = \dfrac{e^{-r/d} + e^{-r/(3d)}}{8\pi d r}$，RGB 三通道各有散射距离 $d$。
- **重要性采样**：解析逆 CDF 生成半径，分层采样 + 黄金角分布角度；每像素随机旋转打散采样图案。
- **自适应样本预算**：根据屏幕覆盖面积分配样本，并受 `Max Filter Sample Num` 限制。$16.56\,d_{max}$ 用于估计样本预算，不是实际采样半径的硬截断。
- **双边权重与自归一化**：深度差计入三维距离 $r' = \sqrt{r^2 + \Delta z^2}$，减少跨深度漏光；除以有效样本权重和，缓解边缘变暗与通道偏色。
- **Pre & Post Scatter**：albedo 在滤波前后各乘 $\sqrt{\rho}$，兼顾颜色渗透与贴图细节；高光不参与散射。
- **透射与厚度**：厚度贴图红通道 × `Thickness (mm)` 提供厚度；启用 AutoThick 后，用主方向光空间的单层入口深度估计厚度，无有效深度时回退到贴图。透射项加入漫反射缓冲后一起滤波。
- **单位**：散射距离与厚度以毫米表示；AutoThick 将世界空间深度差乘 1000，按 1 Unity 单位 = 1 米使用。

<a id="sss-structure"></a>
### 实现结构

```text
AutoThick（可选，先生成主方向光入口深度）
    ↓
SSSDiffuse（MRT：漫反射 + 透射，乘 √albedo；散射参数；深度）
    ↓
SSSFilter（Burley 采样 + 双边权重 → _FilterRT）
    ↓
UniversalForward（滤波结果 × √albedo + 直接光高光 + 环境反射）
```

```text
Assets/SSS-TEST/
├── SSSShaderLibrary/
│   ├── SSSLit.shader            SSSDiffuse、前向合成与 SSSLightDepth Pass
│   └── SSSFilter.shader         屏幕空间 Burley 滤波
├── Script/
│   └── SSSRenderFeature.cs      分配 RT、自动测厚入口深度、绘制漫反射与滤波
├── SSSBurley/                   对照参考实现
├── Material/                    测试材质
├── LearnSSS/                    学习笔记与实现教程
└── Doc/Images/                  效果截图
```

<a id="sss-usage"></a>
### 使用流程

1. 在 URP Renderer 资源上添加 `SSS Render Feature`，`SSS Filter Shader` 选择 `Hidden/SSS/SSSFilter`。
2. 新建材质，Shader 选择 `SSS/SSSLit`，赋给模型。
3. 调整材质参数：
   - `Scatter Color`：RGB 散射距离比例（皮肤可从 `(1, 0.35, 0.2)` 开始）。
   - `Scatter Distance (mm)`：散射距离整体大小，结合模型尺寸调整。
   - `Thickness Map` / `Thickness (mm)`：厚度贴图与毫米缩放；`Transmission Tint`：透射颜色。
4. 调整 Feature 参数：
   - `Auto Thick`（代码字段 `AutoThick`）：启用主方向光单层入口深度估厚，在 `SSSDiffuse` 之前执行。
   - `Max Filter Sample Num`：每像素最大采样数；散射范围越大，通常需要更多样本。
   - `Pixel Num Per Sample`：每多少个像素分配一个样本，越小采样越密。

**已知局限**

- 屏幕空间滤波无法获取屏幕外、被遮挡区域的光照；相邻且深度接近的 SSS 物体可能互相渗光。
- AutoThick 仅支持主方向光的单层入口深度，不能可靠区分重叠物体或多层结构；不满足运行条件时使用厚度贴图。
- 尚未实现附加光源；低采样数下仍有噪点，需提高采样数或配合时域抗锯齿。

<a id="sss-docs"></a>
### 学习文档

| 文档 | 内容 |
| --- | --- |
| [SSS 实现教程](Assets/SSS-TEST/LearnSSS/SSS实现教程.md) | BSSRDF 到工程公式：蒙特卡洛、重要性采样、逆 CDF、双边权重、自归一化与 URP 实现 |
| [SSS 实现教程 2——透射效果](Assets/SSS-TEST/LearnSSS/SSS实现教程2——透射效果.md) | 透射效果的原理与实现 |
| [SSS 学习笔记](Assets/SSS-TEST/LearnSSS/SSS学习笔记.md) | BSSRDF、扩散剖面与屏幕空间近似 |
| [SSS 次表面散射](Assets/SSS-TEST/LearnSSS/SSS次表面散射.md) | 参考文章：Participating Media、BSSRDF、Normalized Diffusion |
| [Unity 实现 SSS 皮肤次表面散射](Assets/SSS-TEST/LearnSSS/Unity实现SSS皮肤次表面散射.md) | 参考文章：URP 下参考 HDRP 的皮肤 SSS 实现 |

<a id="ssao"></a>
## SSAO 环境光遮蔽

基于 URP 的屏幕空间环境光遮蔽（Screen Space Ambient Occlusion）实现，通过法线对齐半球随机采样与分离模糊增强场景几何接触阴影与立体感。

<a id="ssao-features"></a>
### 原理与功能

- **切线空间半球采样**：C# 端预生成 64 个近密远疏非线性分布的半球随机向量，配合 `4×4` 随机旋转向量构建 TBN 矩阵，打散固定采样造成的条纹噪点。
- **深度重建与遮蔽判定**：从 `_CameraDepthTexture` 与 `_CameraNormalsTexture` 重建观察空间位置与法线，将采样点投影回屏幕对比场景深度，并通过 `smoothstep` 进行范围衰减（Range Check），避免远景边缘产生错误黑边。
- **分离模糊与合成**：执行水平 + 垂直两趟分离模糊去除旋转噪点，最终通过 `Blend DstColor Zero` 正片叠底叠回相机颜色缓冲。

<a id="ssao-structure"></a>
### 实现结构

```text
Depth + Normals（URP DepthNormals 输入）
    ↓
SSAO 计算（64 次半球采样 + 4×4 TBN 旋转 → _SSAOTexture）
    ↓
水平 / 垂直分离模糊 → 正片叠底合成回相机颜色缓冲
```

```text
Assets/SSAO/
├── CustomSSAO.cs        URP RendererFeature（采样向量生成、RT 管理与模糊合成）
├── CustomSSAO.shader    SSAO 采样、水平/垂直模糊与 Multiply 合成 Pass
├── SSAO实现思路.md      实现思路与原理笔记
└── Image/               原理与效果配图
```

<a id="ssao-usage"></a>
### 使用流程

1. 在 URP Renderer 资源上添加 `Custom SSAO` Feature。
2. `Ssao Shader` 选择 `CustomSSAO.shader` 对应的 Shader，按需调整 `Sample Radius`、`Blur Spread` 与 `Render Pass Event`（默认 `AfterRenderingOpaques`）。

<a id="ssao-docs"></a>
### 学习文档

| 文档 | 内容 |
| --- | --- |
| [SSAO 实现思路](Assets/SSAO/SSAO实现思路.md) | 半球采样、TBN 随机旋转、Range Check 与分离模糊笔记 |

<a id="ssr"></a>
## SSR 屏幕空间反射

基于 URP Forward 管线的屏幕空间反射实现：通过透视校正光线步进、二分求交与 Jitter Dither 降低步数与消除断层，并将反射结果接入 `MyPBR/PBR` 间接镜面反射以保持能量守恒。

<a id="ssr-features"></a>
### 原理与功能

- **独立 DepthNormals 补写**：在 `CustomSSRRenderFeature` 内自建 `_DepthRT`（`D32_SFloat`）与 `_NormalRT`（`R16G16B16A16_SFloat`），渲染 `0 ~ 2550` 队列的 `DepthNormals` Pass，使 `2550` 队列的反射物体也能参与深度/法线重建。
- **透视校正屏幕步进**：将观察空间反射射线在近平面处截断并投影至屏幕空间，采用 `1/z` 线性插值还原每一步观察空间深度，避免近处漏采样、远处过采样。
- **二分求交 + Jitter Dither + 模糊**：采用 `4×4` Bayer Dither 矩阵扰动步进起点以打散横切台阶，命中后在 `[i-1, i]` 区间进行二分查找收敛交点并做 `_Thickness` 厚度剔除，最后执行水平 + 垂直模糊输出至 `_SsrRT`。
- **PBR 材质预设联动**：`MyPBR/PBR` 通过 `MyPBRShaderGUI` 提供 `Enable SSR` 开关（自动切换 `_SSR_ON` 并将渲染队列调整至 `2550`，排在 `RenderOpaques` 与 `_CameraOpaqueTexture` 拷贝之后、`RenderTransparents` 之前），在 `PBRIndirectLighting.hlsl` 中与预滤波 IBL 贴图 `lerp` 混合后再乘 `EnvBRDF`。

<a id="ssr-structure"></a>
### 实现结构

```text
RenderOpaques (0~2500) → CopyColor (_CameraOpaqueTexture)
    ↓
DepthNormals (0~2550 → _DepthRT + _NormalRT)
    ↓
SSR Raymarching (1/z 透视校正 + Dither + 二分) → 水平/垂直模糊 → _SsrRT
    ↓
RenderTransparents (2550 队列 MyPBR/PBR 采样 _SsrRT 与 IBL 混合)
```

```text
Assets/SSR/
├── CustomSSRRenderFeature.cs          URP RendererFeature（DepthNormals 补写、步进与模糊）
├── CustomSSR.shader                   透视校正步进、二分求交、Dither 与分离模糊 Pass
└── ScreenSpaceReflection_中文翻译.md  Lettier SSR 教程中文翻译与 1/z 透视校正数学推导

Assets/PBR/
├── MyPBR.shader                       Enable SSR 开关与 _SSR_ON 变体分支
├── PBRLibrary/PBRIndirectLighting.hlsl  _SsrRT 与预滤波 IBL 混合
└── Script/Editor/MyPBRShaderGUI.cs    切换 Enable SSR 时自动调整渲染队列（2000 ↔ 2550）
```

<a id="ssr-usage"></a>
### 使用流程

1. 在 URP Renderer 资源上添加 `Custom SSR Render Feature`，`Ssr Shader` 选择 `Custom/CustomSSR`。
2. 调整 Feature 参数：`Max Reflect Distance`、`Step Scale`、`Thickness`、`Max Step Count` 与 `Blur Scale`。
3. 在使用 `MyPBR/PBR` 的材质 Inspector 中勾选 `Enable SSR`（材质队列自动切换为 `2550`）。

**已知局限**

- 单层屏幕空间深度无法获取屏幕外或被前景遮挡的背面/墙面几何信息（被遮挡区域会按厚度剔除并回退至 IBL）。
- 同处 `2550` 队列的反射物体未进入 `_CameraOpaqueTexture`，不支持同队列物体互相反射。

<a id="ssr-docs"></a>
### 学习文档

| 文档 | 内容 |
| --- | --- |
| [Screen Space Reflection 中文翻译与透视校正推导](Assets/SSR/ScreenSpaceReflection_中文翻译.md) | SSR 完整中文翻译及屏幕空间 `1/z` 透视校正步进数学推导 |

<a id="environment"></a>
## 运行环境

- Unity + URP。
- IBL 烘焙需要支持 Compute Shader 的平台。
- AutoThick 需要支持 RFloat 渲染纹理；当前不支持立体相机路径，回退到厚度贴图。
