#pragma once
#ifndef FASTPLAY_SETTINGS_H
#define FASTPLAY_SETTINGS_H

#include <string>

// Config path initialization
void InitConfigPath();

// Settings load/save
void LoadSettings();
void SaveSettings();
void LoadDSPSettings();  // Call after InitEffects()

// Playback state persistence
void SavePlaybackState();
// The current track and position alone, for a playlist SavePlaybackState saved
void SavePlaybackPlace();
void LoadPlaybackState();

// Per-file position tracking
void SaveFilePosition(const std::wstring& filePath);
double LoadFilePosition(const std::wstring& filePath);
// ...for one not loaded, `length` seconds long
double LoadFilePosition(const std::wstring& filePath, double length);

// Seek amount cycling
void CycleSeekAmount(int direction);
double GetCurrentSeekAmount();
bool IsSeekAmountAvailable(int index);
void SpeakSeekAmount();

// Recent files
void AddToRecentFiles(const std::wstring& filePath);

// Read "allow multiple instances" early, before LoadSettings().
bool ReadAllowMultipleInstances();

#endif // FASTPLAY_SETTINGS_H
