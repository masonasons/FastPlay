// VoiceOver text for views that wxWidgets draws itself.
//
// The main window has no controls: an empty view holds the keyboard focus (so every
// key reaches the window's shortcuts) and the status bar is drawn, not an AppKit
// control. Plain views are invisible to VoiceOver, so it found nothing in the window
// but its title bar: it stopped on the window and could not move. Each view given
// text here is shown to it as static text that reads that text.

#include "platform.h"
#include "utils.h"

#import <AppKit/AppKit.h>
#include <wx/window.h>

void SetAccessibleText(wxWindow* window, const std::wstring& text) {
	NSView* view = window->GetHandle();
	if (!view) return;
	if (!view.isAccessibilityElement) {
		view.accessibilityElement = YES;
		view.accessibilityRole = NSAccessibilityStaticTextRole;
	}
	NSString* value = [NSString stringWithUTF8String:WideToUtf8(text).c_str()];
	// Called whenever the status is refreshed: set only what changed. A changed value
	// is not announced; VoiceOver reads it when it next comes to the view.
	if (![view.accessibilityValue isEqual:value]) view.accessibilityValue = value;
}
