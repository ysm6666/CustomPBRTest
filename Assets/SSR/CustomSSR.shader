Shader "Custom/CustomSSR"
{
   
    SubShader
    {
        Tags
        {
            "RenderPipeline"="UniversalPipeline"
        }
        ZWrite Off ZTest Always Cull Off
        
        
        HLSLINCLUDE
        
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
        
        float _BlurScale;
        float _BlurSampleCount;
        TEXTURE2D(_BlitTexture);
        SAMPLER(sampler_BlitTexture);
        
        struct a2v
        {
                uint id : SV_VertexID;
        };

        struct v2f
        {
                float4 positionCS:SV_POSITION;
                float2 uv :TEXCOORD0;
        };
        
         v2f vert(a2v input)
         {
                v2f output;
                output.positionCS=GetFullScreenTriangleVertexPosition(input.id);
                output.uv=GetFullScreenTriangleTexCoord(input.id);
                return output;
         }
        
         
        float4 frag_blur_horizontal(v2f input):SV_Target
        {
             float2 screenUV=input.positionCS/_ScreenParams.xy;
             float4 finalColor=SAMPLE_TEXTURE2D(_BlitTexture,sampler_BlitTexture,screenUV);
            for (int i=1;i<=_BlurSampleCount;i++)
            {
                float2 uv1SS=(input.positionCS.xy+float2(i*_BlurScale,0))/_ScreenParams.xy;
                float2 uv2SS=(input.positionCS.xy-float2(i*_BlurScale,0))/_ScreenParams.xy;
                uv1SS=clamp(uv1SS,0,1);
                uv2SS=clamp(uv2SS,0,1);
                float4 c1=SAMPLE_TEXTURE2D_LOD(_BlitTexture,sampler_BlitTexture,uv1SS,0);
                float4 c2=SAMPLE_TEXTURE2D_LOD(_BlitTexture,sampler_BlitTexture,uv2SS,0);
                finalColor+=c1+c2;
            }
             
             finalColor/=_BlurSampleCount*2+1;
             
             return finalColor;
             
        }
        
        
        float4 frag_blur_vertical(v2f input):SV_Target
        {
             float2 screenUV=input.positionCS/_ScreenParams.xy;
             float4 finalColor=SAMPLE_TEXTURE2D(_BlitTexture,sampler_BlitTexture,screenUV);
            for (int i=1;i<=_BlurSampleCount;i++)
            {
                float2 uv1SS=(input.positionCS.xy+float2(0,i*_BlurScale))/_ScreenParams.xy;
                float2 uv2SS=(input.positionCS.xy-float2(0,i*_BlurScale))/_ScreenParams.xy;
                uv1SS=clamp(uv1SS,0,1);
                uv2SS=clamp(uv2SS,0,1);
                float4 c1=SAMPLE_TEXTURE2D_LOD(_BlitTexture,sampler_BlitTexture,uv1SS,0);
                float4 c2=SAMPLE_TEXTURE2D_LOD(_BlitTexture,sampler_BlitTexture,uv2SS,0);
                finalColor+=c1+c2;
            }
             
             finalColor/=_BlurSampleCount*2+1;
             
             return finalColor;
             
        }
        
        
        ENDHLSL
        
        
        Pass
        {
            HLSLPROGRAM
            
            #pragma vertex vert
            #pragma fragment frag
            
            float _MaxReflectDistance;
            float _StepScale;
            float _Thickness;
            float _MaxStepCount;
            
            // jitter dither map
            static half dither[16] = {
                0.0, 0.5, 0.125, 0.625,
                0.75, 0.25, 0.875, 0.375,
                0.187, 0.687, 0.0625, 0.562,
                0.937, 0.437, 0.812, 0.312
            };
            
            TEXTURE2D(_NormalRT);
            SAMPLER(sampler_NormalRT);
            
            TEXTURE2D(_DepthRT);
            SAMPLER(sampler_DepthRT);
            
            TEXTURE2D(_CameraOpaqueTexture);
            SAMPLER(sampler_CameraOpaqueTexture);
            
           
            
            float4 frag(v2f input):SV_Target
            {
                float2 startPosSS=input.positionCS.xy;
                float rawDepth=SAMPLE_TEXTURE2D(_DepthRT,sampler_DepthRT,input.uv).r;
                
                #if UNITY_REVERSED_Z
                    if (rawDepth<1e-5)return float4(0,0,0,0);
                #else
                    if (rawDepth>1-1e-5) return float4(0,0,0,0);
                #endif
                
                
                float3 normalWS=SAMPLE_TEXTURE2D(_NormalRT,sampler_NormalRT,input.uv).xyz;
                float3 positionWS=ComputeWorldSpacePosition(input.uv,rawDepth,UNITY_MATRIX_I_VP);
                float3 positionVS=mul(UNITY_MATRIX_V,float4(positionWS,1)).xyz;
                float3 normalVS=normalize(TransformWorldToViewNormal(normalWS));
                float3 cameraToPointDirVS=normalize(positionVS);
                float3 reflectDirVS=reflect(cameraToPointDirVS,normalVS);
                
                //射线终点在近平面处截断
                float rayLen=(positionVS.z+reflectDirVS.z*_MaxReflectDistance)>-_ProjectionParams.y?
                            (-_ProjectionParams.y-positionVS.z)/reflectDirVS.z:_MaxReflectDistance;
                
                float3 endPosVS=positionVS+reflectDirVS*rayLen;
                float4 endPosCS=mul(UNITY_MATRIX_P,float4(endPosVS,1));
                float2 endPosSS=((endPosCS.xy/endPosCS.w)*float2(1,_ProjectionParams.x)*0.5+0.5)*_ScreenParams.xy;
                
                
                float2 stepDirSS=endPosSS-startPosSS;
                float stepCount=max(abs(stepDirSS.x),abs(stepDirSS.y))/max(_StepScale,1);
                stepCount=min(stepCount,_MaxStepCount);
                float2 stepVector=stepDirSS/stepCount;
                
                float deltaInvZ = (1.0 / endPosVS.z - 1.0 / positionVS.z) / stepCount;
                float _dither=dither[(int)startPosSS.y%4*4+(int)startPosSS.x%4];
                
                for (float i = 1.0f+_dither; i < stepCount; ++i)
                {
                    
                    float2 stepPos=startPosSS+stepVector*i;
                    
                    float2 stepScreenUV=stepPos.xy/_ScreenParams.xy;
                    if (any(stepScreenUV<0||stepScreenUV>1))
                    {
                        break;
                    }
                   
                    float stepRawDepth=SAMPLE_TEXTURE2D_LOD(_DepthRT,sampler_DepthRT,stepScreenUV,0).r;
                    //LinearEyeDepth(...) 返回正数
                    float stepPosRealDepth=-LinearEyeDepth(stepRawDepth,_ZBufferParams);
                    float stepPosVSDepth=1/((1/positionVS.z)+i*deltaInvZ);
                    //Unity观察空间 相机看向-z
                    if (stepPosVSDepth<stepPosRealDepth)//射线穿过物体
                    {
                        float stepLen=max(abs(stepVector.x),abs(stepVector.y));
                        float left=i-1;
                        float right=i;
                        float mid=(left+right)/2;
                        while (stepLen>1.0f&&left<right)
                        {
                            stepScreenUV=(startPosSS+stepVector*mid).xy/_ScreenParams.xy;
                            stepRawDepth=SAMPLE_TEXTURE2D_LOD(_DepthRT,sampler_DepthRT,stepScreenUV,0).r;
                            //LinearEyeDepth(...) 返回正数
                            stepPosRealDepth=-LinearEyeDepth(stepRawDepth,_ZBufferParams);
                            stepPosVSDepth=1/((1/positionVS.z)+mid*deltaInvZ);
                            if (stepPosVSDepth<stepPosRealDepth)
                            {
                                right=mid;
                            }
                            else
                            {
                                left=mid;
                            }
                            mid=(left+right)/2;
                            stepLen/=2;
                        }
                        stepScreenUV=(startPosSS+stepVector*mid).xy/_ScreenParams.xy;
                        if (abs(stepPosRealDepth-stepPosVSDepth)<_Thickness)
                        {
                            float4 reflectColor=SAMPLE_TEXTURE2D_LOD(_CameraOpaqueTexture,sampler_CameraOpaqueTexture,stepScreenUV,0);
                            return float4(reflectColor.rgb,1);     
                        }
                       
                    }
                }
                return float4(0,0,0,0);
            }
            
            ENDHLSL
        }

            
        Pass
        {
            HLSLPROGRAM
            
            #pragma vertex vert
            #pragma fragment frag_blur_horizontal
            
            ENDHLSL
        }

         Pass
        {
            HLSLPROGRAM
            
            #pragma vertex vert
            #pragma fragment frag_blur_vertical
            
            ENDHLSL
        }
       
    }
}