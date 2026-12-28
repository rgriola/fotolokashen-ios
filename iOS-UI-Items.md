## iOS-UI-Items
# The purpose of this file is for specific UI items and change we need to consider making.  
  
- For the Create, Display and Edit UI condense the UI. 
- For Create and Edit Form use "+" or Chevron to add the field.
- Display: in My Spots: remove tiny fonts, standardize black color for fonts, remove opacity on fonts if used. Font Sizes and Colors must be adjustable from theme config. 
- Location Colors should replicate Web. Since Web and iOS cannot pull from the same file for location colors use a db table. 

- My Spots should appear more like the Yelp UI. 
- Map location : Mini Map Icon Preview needs a pointer added. 
- Icons should only appear at Zoom level 11 or greater, larger icons should be round dots for a better experiecne. 

- Investigate loading photo cache and implementing SQLite for local db device db. 

- Rview this: The Address and GPS data should be editable. Originally we had made it permanent but this prevents a user from adjusting the exact address.  

>>> Non UI Items <<<
- Create a Acfull circle dev envrionment with Image Kit.
- Use Demo accounts, photos and db. 
- Implement ClamAV for back end photo scanning.
- Web UI : Remove current Joyride have 1 step Welcome, Create your first Location

>> Media 
- Create Instructions, update policies on web

>> CI/CD
- Update CI workflow for github. 
- Update CD workflow so only main commit/push/merge is pushed to Preview, no feature branches; maintain manual Promotion to Production.

>> Web App
- Rework the UI for the My Spots Create/Edit, Display. 
- Each field added to the location should be a + to expand the 
field. Display should handling data the same way to keep the UI
Clean

>> iOS App
Create > Camera Premission > Camera Crash on session initalization. Restart of Create > Camera works fime. 


>> iOS Privacy
Privacy is set at share link location. Locations default to private and can be set to public in the share link - not the best way but the way it is now. 

>> iOS 

For Permit Section Create and Edit:
- Remove "Permit Required" Field Yes/No toggle or Drop Down Option in Web/Mobile and iOS
- Remove Any switch or button controlling Permit Cost field value; user is entering this manually. 
- Permit Cost field value only accepts numbers [0-9] to 2 decimal places. Set Default/Minimum value to 0.00 [No Negative Numbers], Max Value 99999.99; There must be a numerical value to save.
- Do not add currency symbol;

>> 
swiftlint lint --no-cache
