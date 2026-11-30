Shader "Custom/CustomSSAO"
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
        
         TEXTURE2D(_BlitTexture);
         SAMPLER(sampler_BlitTexture);
         
         struct a2v
          {
              uint id:SV_VertexID;
          };

          struct v2f
          {
              float4 positionCS:SV_POSITION;
              float2 uv:TEXCOORD0;
          };
         
          
        
          v2f vert(a2v input)
          {
              v2f output;
              output.positionCS=GetFullScreenTriangleVertexPosition(input.id);
              output.uv=GetFullScreenTriangleTexCoord(input.id);
              return output;
          }
        
         
           float _BlurSpread;
            
        float blur_frag_horizontal(v2f input):SV_Target
        {
          float ao=SAMPLE_TEXTURE2D(_BlitTexture,sampler_BlitTexture,input.uv);
          for (int i = 1; i <= 2; ++i)
          {
              float2 sampleUV1=input.uv+float2(1,0)*i*_BlurSpread*(1/_ScreenParams.x);
              float2 sampleUV2=input.uv+float2(-1,0)*i*_BlurSpread*(1/_ScreenParams.x);
              
              sampleUV1=clamp(sampleUV1,0,1);
              sampleUV2=clamp(sampleUV2,0,1);
              
              float ao1=SAMPLE_TEXTURE2D(_BlitTexture,sampler_BlitTexture,sampleUV1);
              float ao2=SAMPLE_TEXTURE2D(_BlitTexture,sampler_BlitTexture,sampleUV2);
              
              ao+=ao1+ao2;
              
          }
            
         ao/=5.0f;
         return  ao;
          
        }
        
        float blur_frag_vertical(v2f input):SV_Target
        {
              float ao=SAMPLE_TEXTURE2D(_BlitTexture,sampler_BlitTexture,input.uv);
              for (int i = 1; i <= 2; ++i)
              {
                  float2 sampleUV1=input.uv+float2(0,1)*i*_BlurSpread*(1/_ScreenParams.y);
                  float2 sampleUV2=input.uv+float2(0,-1)*i*_BlurSpread*(1/_ScreenParams.y);
                  
                  sampleUV1=clamp(sampleUV1,0,1);
                  sampleUV2=clamp(sampleUV2,0,1);
                  
                  float ao1=SAMPLE_TEXTURE2D(_BlitTexture,sampler_BlitTexture,sampleUV1);
                  float ao2=SAMPLE_TEXTURE2D(_BlitTexture,sampler_BlitTexture,sampleUV2);
                  
                  ao+=ao1+ao2;
                  
              }
            
             ao/=5.0f;
             return  ao;
        }
        
        
        ENDHLSL
        
        Pass
        {
          HLSLPROGRAM
          
        
          #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareNormalsTexture.hlsl"
          #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"
         
          #pragma vertex vert
          #pragma fragment frag
          
          float4 _SampleVectors[64];
          float4 _RandomTBRotate[16];
          float _SampleRadius;
          
          float frag(v2f input):SV_Target
          {
              float rawDepth=SampleSceneDepth(input.uv);
              float fragDepth=LinearEyeDepth(rawDepth,_ZBufferParams);
              #if UNITY_REVERSED_Z
                  if (rawDepth<=1e-5)
                  {
                      return 1.0f;
                  }
              #else
                  if (rawDepth>=1-1e-5)
                  {
                      return 1.0f;
                  }
              #endif
              
              float3 normalWS=SampleSceneNormals(input.uv);
              float3 positionWS=ComputeWorldSpacePosition(input.uv,rawDepth,UNITY_MATRIX_I_VP);
              
              int randomRotateIndex_x=input.positionCS.x%4;
              int randomRotateIndex_y=input.positionCS.y%4;
              int randomRotateIndex=randomRotateIndex_y*4+randomRotateIndex_x;
              float2 randomRotate=normalize(_RandomTBRotate[randomRotateIndex].xy);
              
              float3 up=abs(normalWS.y)<0.999?float3(0,1,0):float3(1,0,0);
              float3 baseT=normalize(cross(up,normalWS));
              float3 baseB=normalize(cross(normalWS,baseT));
              
              float3 Tangent=randomRotate.x*baseT+randomRotate.y*baseB;
              float3 BiTangent=-randomRotate.y*baseT+randomRotate.x*baseB;

              float ao=0;
              for (int i = 0; i < 64; ++i)
              {
                   float3 sampleVector=_SampleVectors[i].xyz;
                   float3 sampleVectorWS=float3(dot(float3(Tangent.x,BiTangent.x,normalWS.x),sampleVector),
                                               dot(float3(Tangent.y,BiTangent.y,normalWS.y),sampleVector),
                                               dot(float3(Tangent.z,BiTangent.z,normalWS.z),sampleVector));
                   float3 samplePosWS=positionWS+_SampleRadius*sampleVectorWS;
                   float4 samplePosVS=mul(UNITY_MATRIX_V,float4(samplePosWS,1));
                   float samplePosEyeDepth=-samplePosVS.z;
                   float4 samplePosCS=mul(UNITY_MATRIX_P,samplePosVS);
                   float4 screenPos = ComputeScreenPos(samplePosCS);
                   float2 sampleScreenUV = screenPos.xy / screenPos.w; 
                   float sampleRawDepth=SampleSceneDepth(sampleScreenUV);
                   float sampleEyeDepth=LinearEyeDepth(sampleRawDepth,_ZBufferParams);
                   float isOccluded = (sampleEyeDepth <= samplePosEyeDepth) ? 1.0 : 0.0;
                   // float rangeCheck = smoothstep(0.0, 1.0,abs(fragDepth-sampleEyeDepth)/_SampleRadius);
                   float rangeCheck = smoothstep(0.0, 1.0, _SampleRadius / max(abs(fragDepth - sampleEyeDepth), 1e-5));
                   ao += isOccluded * rangeCheck;
              }
              ao/=64.0f;
              return 1-ao;
              
          }
            
          ENDHLSL
        }

        Pass
        {
            HLSLPROGRAM
            #pragma vertex vert
            #pragma fragment blur_frag_horizontal
            ENDHLSL
        }

        Pass
        {
             HLSLPROGRAM
            #pragma vertex vert
            #pragma fragment blur_frag_vertical
            ENDHLSL
        }

        Pass
        {
            Blend DstColor Zero
             HLSLPROGRAM
             
             #pragma vertex vert
             #pragma fragment frag
             
             float4 frag(v2f input):SV_Target
            {
               float ao =SAMPLE_TEXTURE2D(_BlitTexture,sampler_BlitTexture,input.uv);
              
               return float4(ao,ao,ao,1);
            }
           
            ENDHLSL
        }

    }
}