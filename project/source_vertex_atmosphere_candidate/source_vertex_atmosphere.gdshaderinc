// Stage-only old AtmosphericFog vertex evaluator. Generated losslessly from production compute functions.
// Geometry stays imported. Replaces the source vertex HeightFog value when explicitly enabled.
uniform sampler2D source_vatm_atmo_transmittance : filter_linear, repeat_disable;
uniform sampler2D source_vatm_atmo_irradiance : filter_linear, repeat_disable;
uniform sampler3D source_vatm_atmo_inscatter : filter_linear, repeat_disable;
uniform vec4 source_vatm_atmo_settings0;
uniform vec4 source_vatm_atmo_settings1;
uniform vec4 source_vatm_atmo_settings2;
uniform vec4 source_vatm_atmo_sun_color;
uniform vec4 source_vatm_atmo_sun_dir;
uniform vec4 source_vatm_atmo_disk;
uniform bool source_vatm_enabled = false;
uniform float source_vatm_emissive_normalization = 1.0;
varying vec4 source_vatm_vertex_fog;
const float source_vatm_PI=3.14159265358979323846;
const vec3 source_vatm_BetaRayleighScattering=vec3(0.0058,0.0135,0.0331);
const float source_vatm_HeightScaleMie=1.2;
const vec3 source_vatm_BetaMieExtinction=vec3(0.004/0.9);
const float source_vatm_MieG=0.8;
const float source_vatm_RadiusGround=6360.0;
const float source_vatm_RadiusAtmosphere=6430.0;
const float source_vatm_HeightOffset=0.01;
const int source_vatm_InscatterMuNum=128;
const int source_vatm_InscatterMuSNum=32;
const int source_vatm_InscatterNuNum=8;

/*=============================================================================
	AtmosphereCommon.usf: Functions and variables shared by both rendering and precomputation

	This code contains embedded portions of free sample source code from 
	http://www-evasion.imag.fr/Membres/Eric.Bruneton/PrecomputedAtmosphericScattering2.zip, Author: Eric Bruneton, 
	08/16/2011, Copyright (c) 2008 INRIA, All Rights Reserved, which have been altered from their original version.

	Permission is granted to anyone to use this software for any purpose, including commercial applications, and to alter it and redistribute it freely, subject to the following restrictions:

    1. Redistributions of source code must retain the above copyright notice, 
	   this list of conditions and the following disclaimer.
    2. Redistributions in binary form must reproduce the above copyright notice, 
	   this list of conditions and the following disclaimer in the
       documentation and/or other materials provided with the distribution.
    3. Neither the name of the copyright holders nor the names of its
       contributors may be used to endorse or promote products derived from
       this software without specific prior written permission.

=============================================================================*/
// Arithmetic semantic mapping from retained UE source, verified against local cooked global PS.
vec2 source_vatm_source_atm_GetTransmittanceUV(float source_vatm_Radius, float source_vatm_Mu) 
{
    float source_vatm_U, source_vatm_V;
	source_vatm_V = sqrt((source_vatm_Radius - source_vatm_RadiusGround) / (source_vatm_RadiusAtmosphere - source_vatm_RadiusGround));
	source_vatm_U = atan((source_vatm_Mu + 0.15) / (1.0 + 0.15) * tan(1.5)) / 1.5;
    return vec2(source_vatm_U, source_vatm_V);
}

vec2 source_vatm_source_atm_GetIrradianceUV(float source_vatm_Radius, float source_vatm_MuS) 
{
    float source_vatm_V = (source_vatm_Radius - source_vatm_RadiusGround) / (source_vatm_RadiusAtmosphere - source_vatm_RadiusGround);
    float source_vatm_U = (source_vatm_MuS + 0.2) / (1.0 + 0.2);
    return vec2(source_vatm_U, source_vatm_V);
}

vec4 source_vatm_source_atm_Texture4DSample(float source_vatm_Radius, float source_vatm_Mu, float source_vatm_MuS, float source_vatm_Nu)
{
    float source_vatm_H = sqrt(source_vatm_RadiusAtmosphere * source_vatm_RadiusAtmosphere - source_vatm_RadiusGround * source_vatm_RadiusGround);
    float source_vatm_Rho = sqrt(source_vatm_Radius * source_vatm_Radius - source_vatm_RadiusGround * source_vatm_RadiusGround);
    float source_vatm_RMu = source_vatm_Radius * source_vatm_Mu;
    float source_vatm_Delta = source_vatm_RMu * source_vatm_RMu - source_vatm_Radius * source_vatm_Radius + source_vatm_RadiusGround * source_vatm_RadiusGround;
    vec4 source_vatm_TexOffset = source_vatm_RMu < 0.0 && source_vatm_Delta > 0.0 ? vec4(1.0, 0.0, 0.0, 0.5 - 0.5 / float(source_vatm_InscatterMuNum)) : vec4(-1.0, source_vatm_H * source_vatm_H, source_vatm_H, 0.5 + 0.5 / float(source_vatm_InscatterMuNum));
	float source_vatm_MuR = 0.5 / float(source_vatm_atmo_sun_dir.w) + source_vatm_Rho / source_vatm_H * (1.0 - 1.0 / float(source_vatm_atmo_sun_dir.w));
    float source_vatm_MuMu = source_vatm_TexOffset.w + (source_vatm_RMu * source_vatm_TexOffset.x + sqrt(source_vatm_Delta + source_vatm_TexOffset.y)) / (source_vatm_Rho + source_vatm_TexOffset.z) * (0.5 - 1.0 / float(source_vatm_InscatterMuNum));
    
    
    
    float source_vatm_MuMuS = 0.5 / float(source_vatm_InscatterMuSNum) + (atan(max(source_vatm_MuS, -0.1975) * tan(1.26 * 1.1)) / 1.1 + (1.0 - 0.26)) * 0.5 * (1.0 - 1.0 / float(source_vatm_InscatterMuSNum));
    float source_vatm_LerpValue = (source_vatm_Nu + 1.0) * 0.5 * (float(source_vatm_InscatterNuNum) - 1.0);
    float source_vatm_MuNu = floor(source_vatm_LerpValue);
    source_vatm_LerpValue = source_vatm_LerpValue - source_vatm_MuNu;

    return textureLod(source_vatm_atmo_inscatter, vec3((source_vatm_MuNu + source_vatm_MuMuS) / float(source_vatm_InscatterNuNum), source_vatm_MuMu, source_vatm_MuR), 0.0) * (1.0 - source_vatm_LerpValue) +
           textureLod(source_vatm_atmo_inscatter, vec3((source_vatm_MuNu + source_vatm_MuMuS + 1.0) / float(source_vatm_InscatterNuNum), source_vatm_MuMu, source_vatm_MuR), 0.0) * source_vatm_LerpValue;
}

vec3 source_vatm_source_atm_Transmittance(float source_vatm_Radius, float source_vatm_Mu) 
{
	vec2 source_vatm_UV = source_vatm_source_atm_GetTransmittanceUV(source_vatm_Radius, source_vatm_Mu);
	return textureLod(source_vatm_atmo_transmittance, source_vatm_UV, 0.0).rgb;
}

vec3 source_vatm_source_atm_TransmittanceWithShadow(float source_vatm_Radius, float source_vatm_Mu) 
{
	
    
	return source_vatm_source_atm_Transmittance(source_vatm_Radius, source_vatm_Mu);
}

float source_vatm_source_atm_OpticalDepthWithDistance(float source_vatm_H, float source_vatm_Radius, float source_vatm_Mu, float source_vatm_D) 
{
	float source_vatm_ParticleDensity = 6.2831; 
    float source_vatm_A = sqrt((0.5/source_vatm_H)*source_vatm_Radius);
    vec2 source_vatm_A01 = source_vatm_A * vec2(source_vatm_Mu, source_vatm_Mu + source_vatm_D / source_vatm_Radius);
    vec2 source_vatm_A01Sign = sign(source_vatm_A01);
    vec2 source_vatm_A01Squared = source_vatm_A01*source_vatm_A01;
    float source_vatm_X = source_vatm_A01Sign.y > source_vatm_A01Sign.x ? exp(source_vatm_A01Squared.x) : 0.0;
    vec2 source_vatm_Y = source_vatm_A01Sign / (2.3193*abs(source_vatm_A01) + sqrt(1.52*source_vatm_A01Squared + 4.0)) * vec2(1.0, exp(-source_vatm_D/source_vatm_H*(source_vatm_D/(2.0*source_vatm_Radius)+source_vatm_Mu)));
    return sqrt((source_vatm_ParticleDensity*source_vatm_H)*source_vatm_Radius) * exp((source_vatm_RadiusGround-source_vatm_Radius)/source_vatm_H) * (source_vatm_X + dot(source_vatm_Y, vec2(1.0, -1.0)));
}

vec3 source_vatm_source_atm_Irradiance(float source_vatm_r, float source_vatm_muS) 
{
    vec2 source_vatm_UV = source_vatm_source_atm_GetIrradianceUV(source_vatm_r, source_vatm_muS);
	return textureLod(source_vatm_atmo_irradiance, source_vatm_UV, 0.0).rgb;
}

float source_vatm_source_atm_PhaseFunctionR(float source_vatm_Mu) 
{
    return (3.0 / (16.0 * source_vatm_PI)) * (1.0 + source_vatm_Mu * source_vatm_Mu);
}

float source_vatm_source_atm_PhaseFunctionM(float source_vatm_Mu) 
{
	return 1.5 * 1.0 / (4.0 * source_vatm_PI) * (1.0 - source_vatm_MieG * source_vatm_MieG) * pow( abs(1.0 + (source_vatm_MieG * source_vatm_MieG) - 2.0 * source_vatm_MieG * source_vatm_Mu), -3.0/2.0) * (1.0 + source_vatm_Mu * source_vatm_Mu) / (2.0 + source_vatm_MieG * source_vatm_MieG);
}

vec3 source_vatm_source_atm_GetMie(vec4 source_vatm_RayMie) 
{ 
	
	return source_vatm_RayMie.rgb * source_vatm_RayMie.w / max(source_vatm_RayMie.r, 1e-4) * (source_vatm_BetaRayleighScattering.rrr / source_vatm_BetaRayleighScattering.rgb);
}

vec3 source_vatm_source_atm_AnalyticTransmittance(float source_vatm_R, float source_vatm_Mu, float source_vatm_D) 
{
    return exp(- source_vatm_BetaRayleighScattering * source_vatm_source_atm_OpticalDepthWithDistance(source_vatm_atmo_settings1.w, source_vatm_R, source_vatm_Mu, source_vatm_D) - source_vatm_BetaMieExtinction * source_vatm_source_atm_OpticalDepthWithDistance(source_vatm_HeightScaleMie, source_vatm_R, source_vatm_Mu, source_vatm_D));
}

vec3 source_vatm_source_atm_GetInscatterColor(float source_vatm_FogDepth, vec3 source_vatm_X, float source_vatm_T, vec3 source_vatm_V, vec3 source_vatm_S, float source_vatm_Radius, float source_vatm_Mu, out vec3 source_vatm_Attenuation, bool source_vatm_bIsSceneGeometry) 
{
    vec3 source_vatm_Result = vec3(0., 0., 0.); 	
	source_vatm_Attenuation = vec3(1., 1., 1.);

	float source_vatm_D = -source_vatm_Radius * source_vatm_Mu - sqrt(source_vatm_Radius * source_vatm_Radius * (source_vatm_Mu * source_vatm_Mu - 1.0) + source_vatm_RadiusAtmosphere * source_vatm_RadiusAtmosphere);
    if (source_vatm_D > 0.0) 
	{ 
		
        
        source_vatm_X += source_vatm_D * source_vatm_V;
        source_vatm_T -= source_vatm_D;
        source_vatm_Mu = (source_vatm_Radius * source_vatm_Mu + source_vatm_D) / source_vatm_RadiusAtmosphere;
        source_vatm_Radius = source_vatm_RadiusAtmosphere;
    }

	float source_vatm_Epsilon = 0.005;

	if (source_vatm_Radius < source_vatm_RadiusGround + source_vatm_HeightOffset + source_vatm_Epsilon)
	{
		float source_vatm_Diff = (source_vatm_RadiusGround + source_vatm_HeightOffset + source_vatm_Epsilon) - source_vatm_Radius;
		source_vatm_X -= source_vatm_Diff * source_vatm_V;
		source_vatm_T -= source_vatm_Diff;
		source_vatm_Radius = source_vatm_RadiusGround + source_vatm_HeightOffset + source_vatm_Epsilon;
		source_vatm_Mu = dot(source_vatm_X, source_vatm_V) / source_vatm_Radius;
	}

	if (source_vatm_Radius <= source_vatm_RadiusAtmosphere && source_vatm_FogDepth > 0.) 
	{ 
		vec3 source_vatm_X0 = source_vatm_X + source_vatm_T * source_vatm_V;
		float source_vatm_R0 = length(source_vatm_X0);
		
		float source_vatm_Nu = dot(source_vatm_V, source_vatm_S);
		float source_vatm_MuS = dot(source_vatm_X, source_vatm_S) / source_vatm_Radius;

		float source_vatm_MuHorizon = -sqrt(1.0 - (source_vatm_RadiusGround / source_vatm_Radius) * (source_vatm_RadiusGround / source_vatm_Radius));

		if (source_vatm_bIsSceneGeometry)
		{
			source_vatm_Mu = max(source_vatm_Mu, source_vatm_MuHorizon + source_vatm_Epsilon + 0.15);
		}
		else
		{ 
			source_vatm_Mu = max(source_vatm_Mu, source_vatm_MuHorizon + source_vatm_Epsilon);
		}

		float source_vatm_MuOriginal = source_vatm_Mu;

		float source_vatm_BlendRatio = 0.0;

		if (source_vatm_bIsSceneGeometry)
		{
			source_vatm_BlendRatio = clamp(exp(-source_vatm_V.z) - 0.5,0.0,1.0);
			if (source_vatm_BlendRatio < 1.)
			{
				source_vatm_V.z = max(source_vatm_V.z, 0.15);
				source_vatm_V = normalize(source_vatm_V);
				vec3 source_vatm_X1 = source_vatm_X + source_vatm_T * source_vatm_V;
				float source_vatm_R1 = length(source_vatm_X1);
				source_vatm_Mu = dot(source_vatm_X1, source_vatm_V) / source_vatm_R1; 
			}
		}

		float source_vatm_PhaseR = source_vatm_source_atm_PhaseFunctionR(source_vatm_Nu);
		float source_vatm_PhaseM = source_vatm_source_atm_PhaseFunctionM(source_vatm_Nu);
		vec4 source_vatm_Inscatter = max(source_vatm_source_atm_Texture4DSample(source_vatm_Radius, source_vatm_Mu, source_vatm_MuS, source_vatm_Nu), 0.0);

		if (source_vatm_T > 0.0) 
		{
			
			source_vatm_Attenuation = source_vatm_source_atm_AnalyticTransmittance(source_vatm_Radius, source_vatm_Mu, source_vatm_T);

			float source_vatm_Mu0 = dot(source_vatm_X0, source_vatm_V) / source_vatm_R0;
			float source_vatm_MuS0 = dot(source_vatm_X0, source_vatm_S) / source_vatm_R0;

			if (source_vatm_bIsSceneGeometry)
			{
				source_vatm_R0 = max(source_vatm_R0, source_vatm_Radius);
			}

			if (source_vatm_R0 > source_vatm_RadiusGround + source_vatm_HeightOffset)
			{
				if (source_vatm_BlendRatio < 1.)
				{
					source_vatm_Inscatter = max(source_vatm_Inscatter - source_vatm_Attenuation.rgbr * source_vatm_source_atm_Texture4DSample(source_vatm_R0, source_vatm_Mu0, source_vatm_MuS0, source_vatm_Nu), 0.0);
					
					if (!source_vatm_bIsSceneGeometry ) 
					{
						if (abs(source_vatm_Mu - source_vatm_MuHorizon) < source_vatm_Epsilon)
						{
							float source_vatm_Alpha = ((source_vatm_Mu - source_vatm_MuHorizon) + source_vatm_Epsilon) * 0.5 / source_vatm_Epsilon;

							source_vatm_Mu = source_vatm_MuHorizon - source_vatm_Epsilon;
							source_vatm_R0 = sqrt(source_vatm_Radius * source_vatm_Radius + source_vatm_T * source_vatm_T + 2.0 * source_vatm_Radius * source_vatm_T * source_vatm_Mu);
							source_vatm_Mu0 = (source_vatm_Radius * source_vatm_Mu + source_vatm_T) / source_vatm_R0;

							source_vatm_Mu0 = max(source_vatm_MuHorizon + source_vatm_Epsilon, source_vatm_Mu0);
							vec4 source_vatm_Inscatter0 = source_vatm_source_atm_Texture4DSample(source_vatm_Radius, source_vatm_Mu, source_vatm_MuS, source_vatm_Nu);
							vec4 source_vatm_Inscatter1 = source_vatm_source_atm_Texture4DSample(source_vatm_R0, source_vatm_Mu0, source_vatm_MuS0, source_vatm_Nu);
							vec4 source_vatm_InscatterA = max(source_vatm_Inscatter0 - source_vatm_Attenuation.rgbr * source_vatm_Inscatter1, 0.0);

							source_vatm_Mu = source_vatm_MuHorizon + source_vatm_Epsilon;
							source_vatm_R0 = sqrt(source_vatm_Radius * source_vatm_Radius + source_vatm_T * source_vatm_T + 2.0 * source_vatm_Radius * source_vatm_T * source_vatm_Mu);

							source_vatm_Mu0 = (source_vatm_Radius * source_vatm_Mu + source_vatm_T) / source_vatm_R0;
							source_vatm_Mu0 = max(source_vatm_MuHorizon + source_vatm_Epsilon, source_vatm_Mu0);
							source_vatm_Inscatter0 = source_vatm_source_atm_Texture4DSample(source_vatm_Radius, source_vatm_Mu, source_vatm_MuS, source_vatm_Nu);
							source_vatm_Inscatter1 = source_vatm_source_atm_Texture4DSample(source_vatm_R0, source_vatm_Mu0, source_vatm_MuS0, source_vatm_Nu);
							vec4 source_vatm_InscatterB = max(source_vatm_Inscatter0 - source_vatm_Attenuation.rgbr * source_vatm_Inscatter1, 0.0);

							source_vatm_Inscatter = mix(source_vatm_InscatterA, source_vatm_InscatterB, source_vatm_Alpha);
						}
					}
					else if (source_vatm_BlendRatio > 0.)
					{
						source_vatm_Inscatter = mix(source_vatm_Inscatter,
							(1. - source_vatm_Attenuation.rgbr) * max(source_vatm_source_atm_Texture4DSample(source_vatm_Radius, source_vatm_MuOriginal, source_vatm_MuS, source_vatm_Nu), 0.0), 
							source_vatm_BlendRatio);
					}
				}
				else
				{
					source_vatm_Inscatter = (1. - source_vatm_Attenuation.rgbr) * source_vatm_Inscatter; 
				}
			}
		}
        
        source_vatm_Inscatter.w *= smoothstep(0.00, 0.02, source_vatm_MuS);
        source_vatm_Result = max(source_vatm_Inscatter.rgb * source_vatm_PhaseR + source_vatm_source_atm_GetMie(source_vatm_Inscatter) * source_vatm_PhaseM, 0.0);
    } 

	return source_vatm_Result;
}

vec3 source_vatm_source_atm_GetGroundColor(vec4 source_vatm_SceneColor, vec3 source_vatm_X, float source_vatm_T, vec3 source_vatm_V, vec3 source_vatm_S, float source_vatm_Radius, vec3 source_vatm_Attenuation, bool source_vatm_bIsSceneGeometry)
{
    vec3 source_vatm_Result = vec3(0., 0., 0.); 	
    if (source_vatm_T > 0.0) 
	{ 
		
        
        vec3 source_vatm_X0 = source_vatm_X + source_vatm_T * source_vatm_V;
        float source_vatm_R0 = length(source_vatm_X0);
        vec3 source_vatm_N = source_vatm_X0 / source_vatm_R0;
		source_vatm_N = source_vatm_X0 / source_vatm_R0;
		source_vatm_SceneColor.xyz = clamp(source_vatm_SceneColor.xyz + 0.05,0.0,1.0);

        vec4 source_vatm_Reflectance = source_vatm_SceneColor * vec4(0.2, 0.2, 0.2, 1.0);

        
        float source_vatm_MuS = dot(source_vatm_N, source_vatm_S);
        vec3 source_vatm_SunLight = source_vatm_bIsSceneGeometry ? vec3(0., 0., 0.) : source_vatm_source_atm_TransmittanceWithShadow(source_vatm_R0, source_vatm_MuS);

        
        vec3 source_vatm_GroundSkyLight = source_vatm_source_atm_Irradiance(source_vatm_R0, source_vatm_MuS);

        
        
		vec3 source_vatm_GroundColor = (source_vatm_Reflectance.rgb * (max(source_vatm_MuS, 0.0) * source_vatm_SunLight + source_vatm_GroundSkyLight)) / source_vatm_PI;

        
        if (!source_vatm_bIsSceneGeometry && source_vatm_Reflectance.w > 0.0) 
		{
            vec3 source_vatm_H = normalize(source_vatm_S - source_vatm_V);
            float source_vatm_Fresnel = 0.02 + 0.98 * pow(1.0 - dot(-source_vatm_V, source_vatm_H), 5.0);
            float source_vatm_WaterBrdf = source_vatm_Fresnel * pow(max(dot(source_vatm_H, source_vatm_N), 0.0), 150.0);
            source_vatm_GroundColor += source_vatm_Reflectance.w * max(source_vatm_WaterBrdf, 0.0) * source_vatm_SunLight;
        }

		source_vatm_Result = source_vatm_Attenuation * source_vatm_GroundColor; 
    } 
    return source_vatm_Result;
}

vec3 source_vatm_source_atm_GetSunColor(vec3 source_vatm_X, float source_vatm_T, vec3 source_vatm_V, vec3 source_vatm_S, float source_vatm_Radius, float source_vatm_Mu) 
{
	vec3 source_vatm_TransmittanceValue = source_vatm_Radius <= source_vatm_RadiusAtmosphere ? source_vatm_source_atm_TransmittanceWithShadow(source_vatm_Radius, source_vatm_Mu) : vec3(1.0, 1.0, 1.0); 
    if (source_vatm_T > 0.0) 
	{
        return vec3(0., 0., 0.);
    }
	else 
	{
		float source_vatm_SunDiskMask = step(source_vatm_atmo_settings2.z, dot(source_vatm_V, source_vatm_S));
        return source_vatm_TransmittanceValue * source_vatm_SunDiskMask * (source_vatm_atmo_disk.rgb*source_vatm_atmo_sun_color.w); 
    }
}

vec4 source_vatm_source_atm_evaluate(vec3 source_vatm_camera_cm, vec3 source_vatm_world_ray, float source_vatm_scene_depth_cm) {
    float source_vatm_scale = 0.00001 * source_vatm_atmo_settings1.y;
    vec3 source_vatm_x = source_vatm_camera_cm;
    source_vatm_x.z = (source_vatm_x.z - source_vatm_atmo_settings1.x) * source_vatm_atmo_settings1.z;
    source_vatm_x *= source_vatm_scale;
    source_vatm_x.z += source_vatm_RadiusGround + source_vatm_HeightOffset;
    float source_vatm_radius = length(source_vatm_x);
    vec3 source_vatm_v = normalize(source_vatm_world_ray);
    float source_vatm_mu = dot(source_vatm_x,source_vatm_v)/source_vatm_radius;
    // Native sqrt of a negative discriminant makes T non-positive for sky rays.
    // Use explicit -1 sentinel to preserve branch semantics without undefined NaN propagation.
    float source_vatm_ground_discriminant = source_vatm_radius*source_vatm_radius*(source_vatm_mu*source_vatm_mu-1.0)+source_vatm_RadiusGround*source_vatm_RadiusGround;
    float source_vatm_t = source_vatm_ground_discriminant>=0.0 ? -source_vatm_radius*source_vatm_mu-sqrt(source_vatm_ground_discriminant) : -1.0;
    float source_vatm_depth = source_vatm_scene_depth_cm*source_vatm_scale;
    float source_vatm_fog_depth = max(0.0,source_vatm_depth-source_vatm_atmo_settings2.x);
    float source_vatm_ratio = min(source_vatm_fog_depth*0.1/source_vatm_atmo_settings2.x,1.0);
    bool source_vatm_geometry = source_vatm_depth<100.0*source_vatm_atmo_settings1.y;
    float source_vatm_shadow = 1.0;
    if (source_vatm_geometry) {
        source_vatm_shadow=source_vatm_ratio*source_vatm_atmo_settings0.y;
        source_vatm_t=max(source_vatm_depth+source_vatm_atmo_settings2.y,1.0);
    }
    vec3 source_vatm_attenuation;
    vec3 source_vatm_sun_dir=normalize(source_vatm_atmo_sun_dir.xyz);
    vec3 source_vatm_scattering=source_vatm_source_atm_GetInscatterColor(source_vatm_fog_depth,source_vatm_x,source_vatm_t,source_vatm_v,source_vatm_sun_dir,source_vatm_radius,source_vatm_mu,source_vatm_attenuation,source_vatm_geometry);
    vec3 source_vatm_ground=vec3(0.0);
    if (source_vatm_atmo_disk.w<0.5) {
        source_vatm_ground=source_vatm_source_atm_GetGroundColor(vec4(0.0,0.0,0.0,1.0),source_vatm_x,source_vatm_t,source_vatm_v,source_vatm_sun_dir,source_vatm_radius,source_vatm_attenuation,source_vatm_geometry);
    }
    vec3 source_vatm_sun=vec3(0.0);
    if (source_vatm_atmo_settings2.w<0.5) {
        source_vatm_sun=source_vatm_source_atm_GetSunColor(source_vatm_x,source_vatm_t,source_vatm_v,source_vatm_sun_dir,source_vatm_radius,source_vatm_mu);
    }
    vec3 source_vatm_rgb=(source_vatm_scattering+source_vatm_ground+source_vatm_sun)*source_vatm_atmo_settings0.x*source_vatm_shadow*source_vatm_atmo_sun_color.rgb*source_vatm_atmo_sun_color.w;
    float source_vatm_transmission=mix(clamp(source_vatm_attenuation.r*source_vatm_atmo_settings0.z-source_vatm_atmo_settings0.w,0.0,1.0),1.0,1.0-source_vatm_ratio);
    return vec4(source_vatm_rgb,source_vatm_transmission);
}

