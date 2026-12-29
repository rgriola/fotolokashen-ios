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


>> iOS 
Privacy setting in Edit Location needs to be moved to the share link UI. This is how the Web App handles Privacy Setting; and the default is Private for all settings. Use the Web App privacy settings as a guide.  Review no code yet. 


On save Locations default to private 


in iOS Do a final review of the work we did to make sure create and edit location share the same fields; Edit location should be the guide, if there is a conflict plase ask me.  The edit location privacy setting and photos section is still to be changed, I want to validate this work first.  Also remove dead code. 


>> 
swiftlint lint --no-cache
