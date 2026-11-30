using UnityEditor;
using UnityEngine;

public class MyPBRShaderGUI : ShaderGUI
{
    public override void OnGUI(MaterialEditor materialEditor, MaterialProperty[] properties)
    {
        base.OnGUI(materialEditor, properties);
        Material mat=materialEditor.target as Material;
        var ssrProp = FindProperty("_EnableSSR", properties, false);
        if (mat==null||ssrProp==null)
        {
            return;
        }

        bool enableSSR = ssrProp.floatValue > 0.5f;
        
        int targetQueue=enableSSR?2550:(int)UnityEngine.Rendering.RenderQueue.Geometry;
        if (mat.renderQueue!=targetQueue)
        {
            mat.renderQueue=targetQueue;
            
            EditorUtility.SetDirty(mat);
        }
    }
}