# Profile, Settings and Responsive Updates

- Added My Profile and Settings views to the existing authenticated workspace navigation and account menu.
- Profile name and phone edits continue to use the existing `PUT /api/Employee/me` contract. Email, role and workspace identifiers remain read-only.
- Profile photos are resized in the browser and stored in local browser storage, scoped to the signed-in employee. The current profile update contract has no photo-upload field or endpoint, so photos do not sync to another browser or device.
- Theme preference uses the existing theme controller. Reduced-motion preference is stored locally and applied on workspace load.
- Notification category preferences use the existing `/api/notifications/preferences` read/write service.
- Password reset reuses the existing account-recovery flow. Multi-device session management is not exposed by the current frontend API contract; the Settings view only signs out the current browser session.
- Responsive refinements preserve the existing SynTrace layout, palette and components while adapting the header, navigation rail and content gutters across laptop and mobile breakpoints.
