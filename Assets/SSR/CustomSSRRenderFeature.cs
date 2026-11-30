using System;
using UnityEngine;
using UnityEngine.Experimental.Rendering;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;

public class CustomSSRRenderFeature : ScriptableRendererFeature
{
    [Serializable]
    public class Settings
    {
        public float maxReflectDistance = 10f;
        public float stepScale = 2f;
        public float thickness = 0.05f;
        public float maxStepCount = 50;
        public float blurScale = 5f;
        [Range(0,3)]
        public int blurSampleCount = 2;
        public Shader ssrShader;
        public RenderPassEvent renderPassEvent = RenderPassEvent.AfterRenderingOpaques;
    }
    class CustomRenderPass : ScriptableRenderPass
    {
        private Settings settings;
        private RTHandle ssrRT;
        private Material ssrMat;
        private RTHandle depthRT;
        private RTHandle normalRT;
        private RTHandle tempRT;
        public CustomRenderPass(Settings settings)
        {
            this.settings = settings;
            renderPassEvent = settings.renderPassEvent;
            ssrMat=new Material(settings.ssrShader);
            ConfigureInput(ScriptableRenderPassInput.Color);
        }
        
       
        public override void OnCameraSetup(CommandBuffer cmd, ref RenderingData renderingData)
        {
            var desc=renderingData.cameraData.cameraTargetDescriptor;
            desc.depthBufferBits = 0;
            desc.colorFormat = RenderTextureFormat.ARGB32;
            desc.msaaSamples = 1;
            RenderingUtils.ReAllocateIfNeeded(ref ssrRT, desc);
            RenderingUtils.ReAllocateIfNeeded(ref tempRT, desc);
            desc.graphicsFormat = GraphicsFormat.R16G16B16A16_SFloat;
            RenderingUtils.ReAllocateIfNeeded(ref normalRT, desc);
            
            desc.graphicsFormat = GraphicsFormat.None;
            desc.depthStencilFormat = GraphicsFormat.D32_SFloat;
            RenderingUtils.ReAllocateIfNeeded(ref depthRT, desc);
        }

      
        public override void Execute(ScriptableRenderContext context, ref RenderingData renderingData)
        {
            CommandBuffer cmd = CommandBufferPool.Get("Custom SSR");
            
            cmd.SetRenderTarget(normalRT,depthRT);
            cmd.ClearRenderTarget(true,true,Color.clear);
            DrawingSettings drawingSettings=CreateDrawingSettings(new ShaderTagId("DepthNormals"),ref renderingData, SortingCriteria.CommonOpaque);
            FilteringSettings filteringSettings=new FilteringSettings(new RenderQueueRange(0,2550));
            context.ExecuteCommandBuffer(cmd);
            context.DrawRenderers(renderingData.cullResults,ref drawingSettings,ref filteringSettings);
            cmd.Clear();
            
            CoreUtils.SetRenderTarget(cmd, ssrRT);
            cmd.SetGlobalFloat("_MaxReflectDistance",settings.maxReflectDistance);
            cmd.SetGlobalFloat("_StepScale",settings.stepScale);
            cmd.SetGlobalFloat("_Thickness",settings.thickness);
            cmd.SetGlobalFloat("_MaxStepCount",settings.maxStepCount);
            cmd.SetGlobalTexture("_DepthRT",depthRT);
            cmd.SetGlobalTexture("_NormalRT",normalRT);
            Blitter.BlitTexture(cmd,new Vector4(1,1,0,0),ssrMat,0);
            cmd.SetGlobalTexture("_SsrRT",ssrRT);
            
            cmd.SetGlobalFloat("_BlurScale",settings.blurScale);
            cmd.SetGlobalFloat("_BlurSampleCount",settings.blurSampleCount);
            Blitter.BlitTexture(cmd,ssrRT,tempRT,ssrMat,1);
            Blitter.BlitTexture(cmd,tempRT,ssrRT,ssrMat,2);
            
            context.ExecuteCommandBuffer(cmd);
            CommandBufferPool.Release(cmd);
        }
        
       
        public override void OnCameraCleanup(CommandBuffer cmd)
        {
        }

        public  void Dispose()
        {
            ssrRT?.Release();
            ssrRT=null;
            depthRT?.Release();
            depthRT=null;
            normalRT?.Release();
            normalRT=null;
            tempRT?.Release();
            tempRT = null;
            if (ssrMat!=null)
            {
                CoreUtils.Destroy(ssrMat);
                ssrMat = null;
            }
        }
    }

    CustomRenderPass m_ScriptablePass;
    public Settings m_Settings;

   
    public override void Create()
    {
        if (m_Settings!=null && m_Settings.ssrShader!=null )
        {
            m_ScriptablePass = new CustomRenderPass(m_Settings);     
        }
       
    }

    // Here you can inject one or multiple render passes in the renderer.
    // This method is called when setting up the renderer once per-camera.
    public override void AddRenderPasses(ScriptableRenderer renderer, ref RenderingData renderingData)
    {
        if (m_ScriptablePass!=null && m_Settings.ssrShader!=null )
        {
            renderer.EnqueuePass(m_ScriptablePass);    
        }
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        m_ScriptablePass?.Dispose();
        m_ScriptablePass=null;
    }
}


