#pragma once
#ifndef FASTPLAY_EFFECTS_H
#define FASTPLAY_EFFECTS_H

#include "types.h"

#include <string>
#include <vector>

// Effect initialization
bool InitEffects();
void FreeEffects();

// Stream effect management (Volume, Pitch, Tempo, Rate)
void ToggleStreamEffect(int effectIndex);
bool IsStreamEffectEnabled(int effectIndex);

// DSP effect management
void ToggleDSPEffect(DSPEffectType type);
void EnableDSPEffect(DSPEffectType type, bool enable);
bool IsDSPEffectEnabled(DSPEffectType type);
void ApplyDSPEffects();  // Call after stream creation
void RemoveDSPEffects(); // Call before stream destruction

// Reverb algorithm selection (0=Off, 1=Simple, 2=Advanced)
void SetReverbAlgorithm(int algorithm);

// Loads an impulse response into the convolution reverb. Safe while it plays:
// the effect is out of the chain while it changes.
bool LoadConvolutionIR(const std::wstring& path);

// Parameter getters
float GetParamValue(ParamId id);
const char* GetParamName(ParamId id);
const char* GetParamUnit(ParamId id);
const ParamDef* GetParamDef(ParamId id);

// Parameter setters
void SetParamValue(ParamId id, float value);

// Parameter cycling (builds list from enabled effects)
void CycleParam(int direction);
void AdjustCurrentParam(int direction);
void ResetCurrentParam();
void SetCurrentParamToMin();
void SetCurrentParamToMax();
void AnnounceCurrentParam();
// After the current parameter's value changed: as AnnounceCurrentParam, but Volume
// follows the "Speak volume when adjusted" setting, as Volume Up and Down do.
void AnnounceParamChange();
int GetAvailableParamCount();
// The parameters the effect slider goes through now (those of the enabled
// effects), in order, and the one it is on: for interfaces that show them.
std::vector<ParamId> GetAvailableParamIds();
ParamId GetCurrentParam();
void SetCurrentParam(ParamId id);
// A parameter and its value as AnnounceCurrentParam() says it: "Tempo 5%",
// "Reverb Room: Cathedral", "3D Mode: Binaural".
std::string DescribeParam(ParamId id);

// Reset all effects to default
void ResetEffects();

// Effect presets (save/load/delete named sets of all enabled effects + params)
bool SaveEffectPreset(const std::wstring& name);
bool LoadEffectPreset(const std::wstring& name);
bool DeleteEffectPreset(const std::wstring& name);
std::vector<std::wstring> GetEffectPresetNames();

// Legacy compatibility
float GetEffectValue(EffectType type);
const char* GetEffectName(EffectType type);
const char* GetEffectUnit(EffectType type);
void SetEffectValue(EffectType type, float value);
void CycleEffect(int direction);
void AdjustCurrentEffect(int direction);

#endif // FASTPLAY_EFFECTS_H
