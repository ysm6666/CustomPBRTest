# 从高级渲染管线到 GPU 绘制：通用图形渲染全流程与 Unity 优化底层印证

> 本文梳理现代实时渲染引擎（Unity / UE / 自研引擎）绘制一帧画面的通用底层全流程，从核心 RHI 概念本体出发，并用 Unity 常见渲染优化手段作为印证。

---

## 一、核心 RHI 概念本体（跨图形 API 通用）

RHI 是 Render Hardware Interface（渲染硬件接口） 的缩写，是游戏引擎中位于上层渲染器与底层图形 API（DirectX、Vulkan、Metal、OpenGL 等）之间的一层抽象封装
它的核心目标是：让引擎用一套统一的渲染代码，跑在多个平台和多种图形 API 上，避免为每个平台重写一遍绘制逻辑

现代图形 API（DX12 / Vulkan / Metal / WebGPU）共享同一套硬件抽象，只是命名不同：

| 通用概念 | WebGPU | Vulkan | DX12 | Metal |
|---|---|---|---|---|
| 着色器模块 | `GPUShaderModule` | `VkShaderModule` | DXIL 字节码 | `MTLLibrary` |
| 管线状态对象 (PSO) | `GPURenderPipeline` | `VkPipeline` | `ID3D12PipelineState` | `MTLRenderPipelineState` |
| 资源槽位布局 | `GPUBindGroupLayout` | `VkDescriptorSetLayout` | `RootSignature` | `ArgumentEncoder` |
| 资源绑定组 | `GPUBindGroup` | `VkDescriptorSet` | `DescriptorTable` | `ArgumentBuffer` |
| 命令缓冲 | `GPUCommandBuffer` | `VkCommandBuffer` | `ID3D12GraphicsCommandList` | `MTLCommandBuffer` |

### 1. ShaderModule（着色器模块）
由图形 API 对着色器代码校验/预编译后返回的不透明 GPU 句柄（如 `device.createShaderModule`），本身还不能直接用于绘制，需与渲染状态组合创建 PSO。

### 2. 资源槽位（Group / Binding）与 BindGroupLayout
- Shader 编译成 GPU 机器码后变量名消失，硬件只认数字槽位：`@group(G) @binding(B)`（HLSL 中对应 `space` 与 `register`）。
- **槽位编号来源**：显式声明（如 `: register(t0, space0)`），或未声明时由编译器自动分配（未使用的变量会被裁掉，编号可能重排）。
- **按切换频率分 Group**：
    - `group 0`（Pass 级）：相机矩阵、主光、ShadowMap → 整个 Pass 只绑 1 次。
    - `group 1`（Material 级）：材质数值 Buffer、材质贴图、采样器 → 切换材质时切换。
    - `group 2`（Draw / Instance 级）：单个物体的世界矩阵 → 每个物体切换。
- **`BindGroupLayout`**：纯槽位规格描述（声明每个 `binding` 期望的资源类型：UniformBuffer / Texture / Sampler），不含实际数据。

### 3. PSO（Pipeline State Object，管线状态对象）
- 通过 `device.createRenderPipeline(descriptor)` 创建，必须一次性传入绘制所需的全部静态配置：
    - `vertex`：顶点 ShaderModule + 入口函数 + 顶点缓冲布局
    - `fragment`：片元 ShaderModule + 入口函数 + 输出 RenderTarget 像素格式 + Alpha 混合公式
    - `primitive`：图元拓扑（如三角形列表）+ 背面剔除模式（`cullMode`）
    - `depthStencil`：深度格式 + 深度比较函数 + 深度写入开关 + 模板测试规则
    - `layout`：`GPUPipelineLayout`（包含各组 `BindGroupLayout`）
- **驱动底层实际工作**：
    1. 结合上述渲染状态，将着色器编译成当前显卡（NVIDIA / AMD / Apple）专属的**原生 GPU 机器指令**（不同状态组合会生成不同机器码）；
    2. 静态校验 Shader 输入输出与顶点/RT 格式是否匹配，返回**创建后不可修改（immutable）的对象**。
- 因编译机器码耗时高（毫秒级），引擎必须缓存复用 PSO（PSOCache），严禁在渲染帧循环里重复创建。

### 4. 显存资源实体 vs BindGroup（引用清单）
- **显存资源实体**：真正占用显存的数据对象，包括 `GPUBuffer`（顶点/索引/UniformBuffer）、`GPUTexture`（贴图/RenderTarget）、`GPUSampler`。其中管线中间产生的瞬态 RT 通常由纹理池（TexturePool）按尺寸/格式复用。
- **`BindGroup`**：**不存储像素或字节数据**，本质是一张**指向已有显存资源的引用清单**（按 `binding` 槽位把 `GPUBuffer`、`GPUTextureView`、`GPUSampler` 打包绑定）。销毁 `BindGroup` 不会释放底层资源。

---

## 二、绘制一个场景的完整 4 阶段流程

设定一个极简场景，包含 3 个物体：
- **物体 A**：木箱 1（材质 M1：PBR Shader + 木头贴图，不透明）
- **物体 B**：木箱 2（材质 M1：与 A 完全同材质，仅位置不同）
- **物体 C**：玻璃杯（材质 M2：透明 Shader + 玻璃贴图，开启 Alpha 混合、关闭深度写入）

### 阶段 0：资源准备（加载时一次性完成，不在每帧内）
GPU 无法直接访问 CPU 内存，静态资源须提前上传至显存并建好管线对象：
- **网格上传**：CPU 顶点/索引数组 → `createBuffer` + `writeBuffer` → 显存中的 **VB / IB**。
- **贴图上传**：解码像素数组 → `createTexture` + `writeTexture` → 显存中的 **`GPUTexture` / `GPUTextureView`**。
- **创建 PSO**：编译着色器并调用 `createRenderPipeline` → 产出两个不可变 PSO：
    - `PSO_PBR`（不透明、深度写入开、混合关）
    - `PSO_Glass`（半透明、深度写入关、Alpha 混合开）

### 阶段 1：CPU 收集、剔除与排序（每帧开始，引擎层）
- **输入**：场景物体 `[A, B, C]` + 相机。
- **处理**：
    1. **更新全局 UBO**：计算相机 `View / Proj` 矩阵，通过 `writeBuffer` 写入显存中的 `PassUniformBuffer`。
    2. **剔除（Culling）**：视锥剔除不可见物体，得到可见列表。
    3. **排序（Sorting）**：
        - **不透明队列 `[A, B]`**：按 **PSO / 材质** 归类（减少状态切换），并从近到远排序（利用 Early-Z 减少被遮挡像素的着色开销）。
        - **透明队列 `[C]`**：必须从远到近排序（保证 Alpha 混合顺序正确）。
- **产出**：排好序的绘制列表。

### 阶段 2：CPU 录制命令（每帧核心，图形 API / RHI 层）
CPU 创建 **`CommandEncoder`**，开启 **`RenderPassEncoder`**（指定输出 RenderTarget 并清屏），按顺序录制 GPU 指令：

```typescript
// 绑定 Pass 级全局数据（相机、光照）
pass.setBindGroup(0, passBindGroup);

// ── 画物体 A（木箱 1，材质 M1）──────────────────────────
pass.setPipeline(PSO_PBR);               // ① 切换渲染状态 / Shader   ← SetPass Call +1
pass.setBindGroup(1, matM1_BindGroup);   // ② 绑定材质 M1 贴图与参数
pass.setBindGroup(2, objA_BindGroup);    //    绑定物体 A 世界矩阵
pass.setVertexBuffer(0, boxVB);          //    绑定木箱顶点缓冲
pass.setIndexBuffer(boxIB, 'uint16');    //    绑定木箱索引缓冲
pass.drawIndexed(36);                    // ③ 发起绘制                ← Draw Call +1

// ── 画物体 B（木箱 2，同材质 M1）──────────────────────────
// PSO_PBR、matM1_BindGroup、boxVB/IB 均未变化，全部跳过  ← 0 次 SetPass Call
pass.setBindGroup(2, objB_BindGroup);    //    仅切换物体 B 世界矩阵
pass.drawIndexed(36);                    // ③ 发起绘制                ← Draw Call +1

// ── 画物体 C（玻璃杯，材质 M2）──────────────────────────
pass.setPipeline(PSO_Glass);             // ① 切换渲染状态 / Shader   ← SetPass Call +1
pass.setBindGroup(1, matM2_BindGroup);   // ② 绑定材质 M2 贴图与参数
pass.setBindGroup(2, objC_BindGroup);    //    绑定物体 C 世界矩阵
pass.setVertexBuffer(0, cupVB);          //    绑定杯子顶点缓冲
pass.setIndexBuffer(cupIB, 'uint16');    //    绑定杯子索引缓冲
pass.drawIndexed(120);                   // ③ 发起绘制                ← Draw Call +1

pass.end();
const commandBuffer = encoder.finish();
```

### 阶段 3：提交与 GPU 硬件流水线执行
- **提交**：CPU 调用 **`queue.submit([commandBuffer])`** 将整张指令单发给 GPU，CPU 立即返回准备下一帧（CPU 与 GPU 异步并行）。
- **GPU 硬件对每条 `drawIndexed` 依次执行流水线**：
    1. **输入装配（IA）**：按 IB 从 VB 读取顶点，组装三角形。
    2. **顶点着色器（VS）**：并行将顶点变换到裁剪空间。
    3. **光栅化（Rasterizer）**：按 PSO 配置做背面剔除，将三角形离散为片元并插值属性。
    4. **Early-Z 深度测试**：对比深度缓冲，被遮挡的片元直接丢弃。
    5. **片元着色器（FS）**：读取当前 `BindGroup` 绑定的贴图与参数计算像素颜色。
    6. **输出合并（OM）**：按 PSO 混合规则（不透明覆盖写、透明 Alpha 混合）写入目标 RenderTarget。
- **产出**：最终画面写入帧缓冲并呈现至屏幕。

---

## 三、印证：Unity 渲染名词与优化手段的底层本质

有了上面的完整代码，Unity 中所有看似抽象的优化名词都能一一对号入座。

### 1. Draw Call vs SetPass Call
- **Draw Call**：就是阶段 2 中的 **`pass.drawIndexed(...)`**。数量过多会导致 CPU 准备数据、切换绑定、录制与提交命令成为瓶颈（CPU Bound）。
- **改变渲染状态 / SetPass Call**：对应 **`pass.setPipeline(PSO)`**（切换 Shader 变体或剔除/深度/混合等渲染状态）。需要切换 GPU 硬件管线配置，单次开销远大于一次普通 `drawIndexed`。

### 2. 四大批处理手段到底优化了哪一步？

| 优化手段 | 底层做法 | 减少 Draw Call？ | 减少状态切换 / CPU 准备？ |
|---|---|---|---|
| **Static / Dynamic Batching** | 将多个物体的顶点合并到同一个大 VB/IB，多次 `drawIndexed` 合并为 1 次 | **是** | 是 |
| **GPU Instancing** | 不合并顶点，将多物体矩阵放进数组 Buffer，调用 `drawIndexed(indexCount, instanceCount)` | **是** | 是 |
| **SRP Batcher** | 保持同 PSO，同 Shader 不同材质各自常驻显存 CBUFFER，物体矩阵合入大 Buffer 按偏移读取 | **否** | **是（核心收益）** |

### 3. 深入印证：SRP Batcher 底层代码对比
假设物体 A（木头材质 M1）与物体 B（石头材质 M2）使用**同一个 PBR Shader**，但颜色数值和贴图都不同。

#### 传统慢路径（无 SRP Batcher）
每帧切换材质 M1 → M2 时，CPU 都要重复最昂贵的脏活：
```typescript
// 画物体 A (M1)
cpuCollectMaterialProps(matM1, tempCpuArray);          // ❌ CPU 逐项收集属性
queue.writeBuffer(tempMaterialBuffer, 0, tempCpuArray);// ❌ 每帧重新上传显存
const tempBG_A = device.createBindGroup(...);          // ❌ 每帧临时重建绑定
queue.writeBuffer(tempObjBuffer, 0, objA.matrix);
pass.setPipeline(PSO_PBR);
pass.setBindGroup(1, tempBG_A);
pass.setBindGroup(2, tempObjBG_A);
pass.drawIndexed(36);

// 画物体 B (M2，同 Shader 不同贴图)
cpuCollectMaterialProps(matM2, tempCpuArray);          // ❌ 再次收集 M2 属性
queue.writeBuffer(tempMaterialBuffer, 0, tempCpuArray);// ❌ 再次上传显存
const tempBG_B = device.createBindGroup(...);          // ❌ 再次重建绑定
queue.writeBuffer(tempObjBuffer, 0, objB.matrix);
pass.setPipeline(PSO_PBR);                             // ❌ 伴随完整状态重设
pass.setBindGroup(1, tempBG_B);
pass.setBindGroup(2, tempObjBG_B);
pass.drawIndexed(36);
```

#### SRP Batcher 快路径
- **材质常驻**：M1、M2 各自的 `UnityPerMaterial` CBUFFER 与 BindGroup 在创建/修改时写入显存并持久保存，之后每帧 **0 收集、0 上传、0 重建**。
- **物体合批缓冲**：每帧一次性把 A、B 矩阵上传到一个大 `UnityPerDraw` Buffer。
```typescript
queue.writeBuffer(bigPerDrawBuffer, 0, [objA.matrix, objB.matrix]);

// ★ 整个 Batch 只切 1 次 PSO
pass.setPipeline(PSO_PBR);

// 画物体 A (M1)
pass.setBindGroup(1, matM1_PersistentBG);        // ✅ 仅切现成指针（含 M1 CBUFFER + 木头贴图）
pass.setBindGroup(2, bigPerDrawBG, [offset_A]);  // ✅ 动态偏移指向 A 矩阵
pass.setVertexBuffer(0, boxVB);
pass.drawIndexed(36);                            // Draw Call #1

// 画物体 B (M2，换了贴图与参数，同 Shader)
pass.setBindGroup(1, matM2_PersistentBG);        // ✅ 不切 PSO，仅切现成指针（含石头贴图）
pass.setBindGroup(2, bigPerDrawBG, [offset_B]);  // ✅ 动态偏移指向 B 矩阵
pass.setVertexBuffer(0, rockVB);
pass.drawIndexed(36);                            // Draw Call #2
```
**关键结论**：切换一个已经建好、常驻显存的 `BindGroup` 指针本身极廉价；SRP Batcher 的巨大收益来自**消灭了切 PSO + 每帧 CPU 收集上传材质参数 + 每帧重建绑定**。

### 4. 由底层直接推导出的 SRP Batcher 规则
1. **数值属性漏在 `UnityPerMaterial` 外面 → 彻底失效**：漏在外面会进入 `$Globals` CBUFFER，引擎无法靠单一常驻 `UnityPerMaterial` 显存块驱动，直接标记 Shader `not compatible`。
2. **纹理与采样器不能写进 `UnityPerMaterial`**：`CBUFFER` 是纯字节内存，硬件上无法存放 `Texture2D` / `SamplerState` 句柄（它们在 `BindGroup` 里占各自独立槽位）。但纹理配套的 `float4 _BaseMap_ST` 是纯数值，若 Shader 使用了它，**必须写进 `UnityPerMaterial` 内**。
3. **同 Shader 换不同纹理 → 不打断 SRP Batcher**：不改变 PSO，仅切换已缓存的材质绑定指针。
4. **同 Shader 换不同 Shader 变体（宏不同）→ 必然打断**：不同变体编译出不同机器码 → 不同 PSO → 必须调用 `setPipeline`。
5. **同 Shader 改渲染状态（如 `Cull Back` 改 `Cull Off`）→ 必然打断**：状态变化导致生成不同 PSO。

*(延伸：若想连切换材质 `setBindGroup` 都省掉、把大量不同贴图物体合并成 1 次 Draw Call，现代引擎采用的是 **Bindless 全局纹理数组 + GPU-Driven Indirect Draw**。)*