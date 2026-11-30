# SSAO（屏幕空间环境光遮蔽）：从原理解析到 Unity URP 实现

在基础光照和常规 PBR 中，直接光照负责勾勒主光源的明暗与阴影，而物体背光面与暗部的亮度通常由一个比较均匀的环境光（如球谐光照 SH 或立方体贴图 IBL）填充。这种做法忽略了一个常见现象：**墙角、模型褶皱、物体贴地接触处，来自四面八方的散射光大部分被周围几何体挡住了**，现实中这些地方应该明显更暗。如果缺少这层暗部细节，物体放在地面上就会显得像“飘在空中”。

为了补上这层接触阴影，我们需要估算每个表面点周围被遮挡的程度——这就是 **环境光遮蔽（Ambient Occlusion, AO）**。

环境光遮蔽这一技术如果直接对场景真实几何体发射大量射线，性能开销在实时渲染中难以承受。2007 年 Crytek 公司在《孤岛危机》中提出了 **屏幕空间环境光遮蔽（Screen-Space Ambient Occlusion, SSAO）**：不再遍历真实几何体，而是直接利用当前帧已经渲染好的屏幕深度图与法线图来估算遮蔽量，以极低的固定开销获得自然的接触阴影。

**SSAO 的核心思路**：对屏幕上每个像素还原出它对应的三维表面点，在周围的三维探测区域内撒点，再把探测点投影回屏幕去和深度图里的真实表面深度作对比——落在真实表面背后的探测点越多，说明这个位置越封闭，最终获得的环境光就越少。

<img src="Image/ssao_crysis_circle.png" alt="示意图" style="background-color:#ffffff; padding:8px; border-radius:6px;" />

---

## 一、SSAO 具体思路

结合当前工程实现（`Assets/SSAO/CustomSSAO.cs` 与 `Assets/SSAO/CustomSSAO.shader`），整套流程分为 **采样** 与 **计算 AO** 两大部分。

### 采样阶段

#### 1. 如何随机采样
如果在 Shader 里让每个像素每帧现算完全随机的采样方向，画面会像电视雪花一样剧烈闪烁；而如果全屏像素共用完全相同的方向，又会出现明显条带。工程上采用 **“固定采样核心 + 小块平铺旋转”** 的组合：
- **CPU 预生成固定采样核心**：初始化时在 C# 端生成 64 个切线空间向量，存入 `_SampleVectors[64]` 传给 Shader，全屏所有像素共用这一组点。
- **4×4 屏幕平铺旋转**：在 CPU 预生成 16 个切线平面内的随机 2D 方向 `_RandomTBRotate[16]`（`z = 0`）。Shader 中通过片元像素坐标对 4 取余（`positionCS.xy % 4`），让相邻 4×4 像素块平铺循环这 16 个旋转方向。
- **正确的局部坐标系旋转**：为了避免 `z = 0` 向量直接做世界空间正交化时在侧墙退化，先在世界空间用稳定参考轴（`abs(normalWS.y) < 0.999 ? (0,1,0) : (1,0,0)`）与 `normalWS` 建好基准切线轴 `baseT / baseB`，再把单位化后的随机 2D 向量 `(cosθ, sinθ)` 用来旋转这对基准轴：
  ```hlsl
  float3 Tangent   =  randomRotate.x * baseT + randomRotate.y * baseB;
  float3 BiTangent = -randomRotate.y * baseT + randomRotate.x * baseB;
  ```
  等价于让采样核心绕着表面法线在切平面内做完整的 360° 随机旋转，且只需在循环外计算一次。

#### 2. 平衡样本数量
- **样本太少且无旋转**：相邻一片像素朝完全相同的有限个方向探测，当曲面跨过某个障碍边缘时，遮蔽比例会同步阶跃跳变，切出类似卡通二分或等高线的**条带伪影（Banding）**。
- **引入 4×4 随机旋转后**：整齐的条带被打散成周期为 4×4 的高频细碎噪点，配合后续小范围模糊即可平滑消除，从而在可接受的样本数（如 64 或 32）下得到干净的结果。

#### 3. 样本分布范围
- **为什么不用球体（Crytek 早期方案）**：围绕表面点朝 360° 整个球体撒点，会导致整整 50% 的样本必然落在表面背面（墙体内部），使完全平整的墙面也平白带上 50% 自遮蔽，整体灰蒙蒙且浪费一半算力。
- **法向半球核心**：只在切线空间沿法线朝外的正半球生成样本（$x, y \in [-1, 1],\, z \in [0, 1]$），保证探测点全部位于表面外侧空气中，再乘以面板可调的 `_SampleRadius` 控制物理探测半径（当前工程默认 `0.5f`）。

#### 4. 非均匀分布样本
决定接触阴影锐利度的是**紧贴表面缝隙**的近处几何遮蔽，均匀撒满整个半球会把大量样本浪费在外圈。因此在生成样本长度时加入二次方加速插值，使样本**近密远疏**：

$$
\text{scale} = \frac{i}{N}, \qquad \text{scale} = \mathrm{lerp}\left(0.1,\; 1.0,\; \text{scale}^2\right)
$$

这样超过一半的样本会集中在半径 $1/4$ 的内圈；下限取 `0.1` 是避免样本重合到原点自身引起深度精度自遮蔽。**在 Shader 中将采样向量从切线空间变换到世界空间后，切记不要再做 `normalize`**，否则会把好不容易缩放出来的近密远疏分布全部拉回最外层球壳。

---

### 计算 AO 阶段

#### 1. 边缘控制（深度范围检测 `rangeCheck`）
把世界空间的探测点 `samplePosWS` 投影回屏幕 `sampleScreenUV` 并采样真实表面深度 `sampleEyeDepth` 后，当 `sampleEyeDepth <= samplePosEyeDepth` 时，说明真实表面比探测点更靠近相机，计为遮挡。

但屏幕里紧挨着的两个像素在 3D 空间可能隔了好几米：计算背景墙靠近前景物体轮廓的像素时，探测点刚好投影到几米前的前景物体上，也会满足 `sampleEyeDepth <= samplePosEyeDepth`，从而在背景墙上画出一圈厚重黑晕（Halo）。

因此必须乘上深度范围检测权重，对比中心点深度 `fragDepth` 与采样处真实表面深度 `sampleEyeDepth` 的差距：

$$
\text{rangeCheck} = \mathrm{smoothstep}\!\left(0,\; 1,\; \frac{R}{\max(|d_{\text{frag}} - d_{\text{sample}}|,\; 10^{-5})}\right)
$$

（其中 $R$ 即代码里的 `_SampleRadius`）

- **贴近表面的真正褶皱**（深度差 $\ll$ `_SampleRadius`）：比值 $\ge 1.0$，`rangeCheck = 1.0`，细小缝隙遮蔽完整保留；
- **相距很远的前景轮廓**（深度差 $\gg$ `_SampleRadius`）：比值很小，权重平滑衰减趋近于 `0`，消除假黑晕；
- **注意分子分母方向**：若误写成 `深度差 / _SampleRadius`，单调性会完全反转——近处褶皱全被抹白，远处轮廓黑晕反而被 100% 放行。

#### 2. 平均样本
循环累加每次样本的 `isOccluded * rangeCheck` 后除以总样本数 `64.0f`（注意在 HLSL 中使用浮点常量，避免 `1/64` 整数除法直接算成 `0`），再用 `1.0 - ao` 反转输出：**`1.0` 表示完全无遮挡（纯白），`0.0` 表示完全遮挡（纯黑）**。

#### 3. 模糊噪点
4×4 随机旋转会在原始 `ssaoRT` 上留下 4×4 周期的颗粒感。当前工程在 Pass 1 与 Pass 2 实现了**横竖分离的 5-tap 模糊**（水平 5 次 + 垂直 5 次，通过 `_BlurSpread` 控制步距），在 `ssaoRT` 与 `tempRT` 之间两次 Blit 平滑掉旋转噪点。若需要更锐利的物体边缘，可进一步在模糊权重里加入深度差与法线点积（双边保边滤波）。

#### 4. 融合颜色
在 `AfterRenderingOpaques` 阶段，Pass 3 使用硬件乘法混合 `Blend DstColor Zero`，将模糊后的 `float4(ao, ao, ao, 1)` 直接 Blit 回相机颜色缓冲 `cameraColorTargetHandle`：
- 借助 `RenderBufferLoadAction.Load` 保留已渲染的不透明物体画面，并用 `RenderBufferStoreAction.Store` 写回显存供后续天空盒与后处理使用；
- 最终 `cameraColor = cameraColor * ao` 即可在不额外拷贝相机颜色纹理的前提下完成叠乘。（在更严格的自定义 PBR 管线中，也可以将 `_SSAOTexture` 仅乘在间接光 / 环境光分量上，避免压暗受主光源直射的区域。）

---

## 二、SSAO 具体实现注意事项

在 Unity URP 14（D3D11 / Reversed-Z）中落地时，以下工程细节需要特别对齐：

1. **URP 生命周期与 `ConfigureInput` 时机**
   - `ConfigureInput(ScriptableRenderPassInput.Normal | ScriptableRenderPassInput.Depth)` 必须在 `Pass` 构造函数或 `AddRenderPasses` 入队前调用；写在 `OnCameraSetup` 中会错过 `Renderer.Setup()` 对前置 Pass 的调度。
   - `ConfigureInput` 内部是直接赋值而非按位累加，多个需求必须用按位或 `|` 合并写在同一行。

2. **无源全屏绘制与 RT 配置**
   - Pass 0 不需要输入 `_BlitTexture`，使用 `CoreUtils.SetRenderTarget(cmd, ssaoRT)` 配合 `Blitter.BlitTexture(cmd, new Vector4(1, 1, 0, 0), ssaoMat, 0)` 直接发射全屏三角形。
   - 分配 `ssaoRT` 和 `tempRT` 时需显式设置 `desc.depthBufferBits = 0` 与 `desc.msaaSamples = 1`，避免单通道 `R16` 纹理继承主相机的 MSAA4x 而产生多余的 `ResolveAA` 开销，并在 `Dispose()` 中同步释放两张 RT 与材质。

3. **深度、法线纹理数值与 Reversed-Z**
   - `_CameraDepthTexture` 存储的是 `[0, 1]` 非线性原始深度（D3D11 Reversed-Z 下近平面为 `1`，天空盒为 `0`）。片元着色器开头必须先用 `UNITY_REVERSED_Z` 宏早退跳过天空盒，否则天空盒在 `_CameraNormalsTexture` 中的全零法线 `(0, 0, 0)` 会导致后续 `cross / normalize` 产生 `NaN`。
   - Forward 模式下 `_CameraNormalsTexture` 直接存储有符号世界空间法线（`[-1, 1]`），前提是场景物体所用 Shader 正确实现了 `DepthNormals` Pass（若 `DepthNormals` Pass 输出全 0，对应物体表面法线缺失，计算结果会退化为纯白无 AO，如下方对比图中的右侧模型）。
   - 将世界空间探测点投影回屏幕 UV 时，优先使用 `ComputeScreenPos(samplePosCS)` 自动处理平台纵向 UV 翻转，并用正值距离 `LinearEyeDepth` 与 `-samplePosVS.z` 统一深度比较方向。

4. **HLSL 与材质防呆**
   - HLSL uniform 数组不能留空括号，需定长声明（`float4 _SampleVectors[64]`、`float4 _RandomTBRotate[16]`）。
   - 横竖模糊采样偏移分别严格对应 `1 / _ScreenParams.x` 与 `1 / _ScreenParams.y`。
   - Renderer Feature 的 `Create()` 中需判空 `Setting.ssaoShader`，`Execute()` 开头判空 `ssaoMat` 与 RT，防止未赋值时抛出异常中断 `CommandBuffer` 释放；测试自研 SSAO 时记得在 Renderer 资产中关闭内置 `SSAO` Feature。

---

## 三、效果对比

在当前 URP 工程中关闭与开启 `CustomSSAO` 的画面对比（注意观察左侧墙角交界处、左兔表面褶皱及贴地接触阴影；右兔因所用 `SSSLit` 材质的 `DepthNormals` Pass 未输出真实法线，当前保留纯白未参与遮蔽）：

| 关闭 SSAO | 开启 CustomSSAO |
|---|---|
| ![关闭 SSAO](Image/ssao%20(2).png) | ![开启 CustomSSAO](Image/ssao%20(1).png) |
