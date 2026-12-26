# SynTrace Account Center — Profile and Settings

- Rebuilt My Profile as a full account page with a profile hero, identity and contact information, workspace membership, account status, and direct account actions.
- Rebuilt Settings as a full account center with dedicated General, Appearance, Notifications, Security, and Privacy sections and a responsive in-page settings navigation.
- Moved Profile and Settings into a dedicated account area at the bottom of the workspace rail, so they are not buried after workspace navigation. The account menu in the top bar also links directly to both pages.
- Profile name and phone edits continue to use the existing `PUT /api/Employee/me` contract. Email, role and workspace identifiers remain read-only.
- Profile photos are resized in the browser and stored in local browser storage, scoped to the signed-in employee. The current profile update contract has no photo-upload field or endpoint, so photos do not sync to another browser or device.
- Theme preference uses the existing theme controller. Reduced-motion preference is stored locally and applied on workspace load.
- Notification category preferences use the existing `/api/notifications/preferences` read/write service.
- Password reset reuses the existing account-recovery flow. Multi-device session management is not exposed by the current frontend API contract; the Settings view only signs out the current browser session.
- The account pages and account navigation adapt for desktop, laptop, tablet and mobile layouts while retaining SynTrace's navy, cyan and mint visual identity.
- No backend, AI-service, Flutter or API contract files were changed.
