Shader "MyPBR/PBR"
{
    Properties
    {
        _BaseColor("Base Color",Color)=(1,1,1,1)
        _Smoothness("Smoothness",Range(0,1))=0
        _Metallic("Metallic",Range(0,1))=0
        
        [Toggle(_SSR_ON)]_EnableSSR("Enable SSR",Float)=0
    }

    SubShader
    {
        Tags{
            "RenderType"="Opaque"
            "Queue"="Geometry"
            "RenderPipeline"="UniversalPipeline"
        }
        Pass
        {
            Tags{"LightMode"="UniversalForward"}
            HLSLPROGRAM
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"
            #include "PBRLibrary/PBRLighting.hlsl"
            #pragma vertex vert
            #pragma fragment frag
            #pragma shader_feature_local _SSR_ON
            
            struct a2v
            {
                float4 postionOS:POSITION;
                float3 normalOS:NORMAL;
            };

            struct v2f
            {
                float4 postionCS:SV_POSITION;
                float3 normalWS:NORMAL;
                float3 positionWS:TEXCOORD0;
            };
            
            CBUFFER_START(UnityPerMaterial)
            float4 _BaseColor;
            float _Smoothness;
            float _Metallic;
            CBUFFER_END
            
           

            v2f vert(a2v input)
            {
                v2f output;
                output.postionCS=TransformObjectToHClip(input.postionOS.xyz);
                output.normalWS=TransformObjectToWorldNormal(input.normalOS);
                output.positionWS=TransformObjectToWorld(input.postionOS);
                return output;
            }

            float4 frag(v2f input):SV_Target
            {
                Light mainLight=GetMainLight();
                CustomSurfaceData surfaceData;
                surfaceData.albedo=_BaseColor;
                surfaceData.metallic=_Metallic;
                surfaceData.roughness=1-_Smoothness;
                surfaceData.normalWS=input.normalWS;
                float3 viewDirWS=normalize(GetCameraPositionWS()-input.positionWS);
                float2 screenUV=input.postionCS.xy/_ScreenParams.xy;
                
                float3 finalColor=float3(0,0,0);
                #ifdef _SSR_ON
                    finalColor=CustomPBR_SSR(surfaceData,mainLight,viewDirWS,screenUV);
                #else
                    finalColor=CustomPBR(surfaceData,mainLight,viewDirWS);
                #endif
                
                return float4(finalColor,1);
            }

            ENDHLSL
        }

        
        


        Pass
        {
            Tags {"LightMode"="DepthNormals"}
            HLSLPROGRAM
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #pragma vertex vert
            #pragma fragment frag

            struct a2f
            {
                float4 positionOS:POSITION;
                float3 normalOS:NORMAL;
            };

            struct v2f
            {
                float4 positionCS:SV_POSITION;
                float3 normalWS:TEXCOORD0;
            };
            
            v2f vert(a2f input)
            {
                v2f output;
                output.positionCS=TransformObjectToHClip(input.positionOS);
                output.normalWS=TransformObjectToWorldNormal(input.normalOS);
                return output;
            }
            
            float4 frag(v2f input):SV_Target
            {
                float3 normalWS=normalize(input.normalWS);
                return float4(normalWS,1.0f);
            }
            
            ENDHLSL
        }
    }
    
    CustomEditor "MyPBRShaderGUI"
}