using System;
using System.Collections.Generic;
using System.Numerics;
using Unity.Mathematics;
using Unity.VisualScripting;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;
using Object = System.Object;
using Random = UnityEngine.Random;
using Vector3 = UnityEngine.Vector3;
using Vector4 = UnityEngine.Vector4;

public class CustomSSAO : ScriptableRendererFeature
{
    [Serializable]
    public class Settings
    {
        public Shader ssaoShader;
        public RenderPassEvent renderPassEvent = RenderPassEvent.AfterRenderingOpaques;
        public float sampleRadius=0.5f;
        public float blurSpread=3f;
    }
    
    class CustomRenderPass : ScriptableRenderPass
    {
         
         private  const  int sampleCount=64;
         private float sampleRadius;
         private float blurSpread;
         
         private  Vector4[] randomSampleVectors=new Vector4[sampleCount];
         private  Vector4[] randomTBRotate=new  Vector4[16];
         private RTHandle ssaoRT;
         private Material ssaoMat;
         private RTHandle tempRT;
         
         public CustomRenderPass(Settings settings)
         {
             Shader ssaoShader=settings.ssaoShader;
             this.sampleRadius = settings.sampleRadius;
             this.blurSpread = settings.blurSpread;
             for (int i = 0; i < sampleCount; i++)
             {
                 Vector3 randomVector=new Vector3(Random.value*2-1,Random.value*2-1,Random.value);
                 float scale = (float)i / sampleCount;
                 scale = math.lerp(0.1f, 1.0f, scale * scale);
                 Vector4 sampleVector=new Vector4(randomVector.normalized.x, randomVector.normalized.y, randomVector.normalized.z, 0)*scale;
                 randomSampleVectors[i] = sampleVector;
             }

             for (int i=0;i<16;i++)
             {
                 Vector3 randomRotate=new Vector3(Random.value*2-1,Random.value*2-1,0f);
                 randomTBRotate[i]=new Vector4(randomRotate.x, randomRotate.y, randomRotate.z, 0);
             }

             if (ssaoShader!=null)
             {
                 ssaoMat=new Material(ssaoShader);    
             }
             ConfigureInput(ScriptableRenderPassInput.Normal | ScriptableRenderPassInput.Depth);
         }
         
        public override void OnCameraSetup(CommandBuffer cmd, ref RenderingData renderingData)
        {
           
            var desc=renderingData.cameraData.cameraTargetDescriptor;
            desc.colorFormat = RenderTextureFormat.R16;
            desc.depthBufferBits = 0;
            desc.msaaSamples = 1;
            RenderingUtils.ReAllocateIfNeeded(ref ssaoRT, desc,filterMode:FilterMode.Point);
            RenderingUtils.ReAllocateIfNeeded(ref tempRT, desc, filterMode: FilterMode.Point);
        }

       
        public override void Execute(ScriptableRenderContext context, ref RenderingData renderingData)
        {
            CommandBuffer cmd = CommandBufferPool.Get("CustomSSAO");
            CoreUtils.SetRenderTarget(cmd, ssaoRT);
            cmd.SetGlobalVectorArray("_SampleVectors", randomSampleVectors);
            cmd.SetGlobalVectorArray("_RandomTBRotate",randomTBRotate);
            cmd.SetGlobalFloat("_SampleRadius", sampleRadius);
            Blitter.BlitTexture(cmd, new Vector4(1, 1, 0, 0), ssaoMat, 0);
            cmd.SetGlobalTexture("_SSAOTexture",ssaoRT);
            cmd.SetGlobalFloat("_BlurSpread",blurSpread);
            Blitter.BlitTexture(cmd,ssaoRT,tempRT,ssaoMat,1);
            Blitter.BlitTexture(cmd,tempRT,ssaoRT,ssaoMat,2);
            
            Blitter.BlitCameraTexture(cmd,ssaoRT,renderingData.cameraData.renderer.cameraColorTargetHandle,
                RenderBufferLoadAction.Load,RenderBufferStoreAction.Store,ssaoMat,3);
            
            
            context.ExecuteCommandBuffer(cmd);
            CommandBufferPool.Release(cmd);
        }

        // Cleanup any allocated resources that were created during the execution of this render pass.
        public override void OnCameraCleanup(CommandBuffer cmd)
        {
            
        }

        public void Dispose()
        {
            ssaoRT?.Release();
            ssaoRT=null;
            tempRT?.Release();
            tempRT=null;
            if (ssaoMat!=null)
            {
                CoreUtils.Destroy(ssaoMat);
                ssaoMat=null;
            }
        }
        
    }

    CustomRenderPass m_ScriptablePass;

    public Settings Setting;
    
    public override void Create()
    {
        if (Setting != null)
        {
            m_ScriptablePass = new CustomRenderPass(Setting);
        }
        
    }

   
    public override void AddRenderPasses(ScriptableRenderer renderer, ref RenderingData renderingData)
    {
        if (m_ScriptablePass!=null)
        {
            
            renderer.EnqueuePass(m_ScriptablePass);    
        }
        
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        m_ScriptablePass?.Dispose();
    }
}


