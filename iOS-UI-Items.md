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

>> 

iOS showed a warning in Edit Location Details >  Message : Updating Photos (long pause) then "Photos Didn't fully load.  Reopen to edit them." 

iOS did not crash but the UI would not activate the save button after making a "Set Primary Photo" selector. In this state I opened the Add Photos button then immediately closed it and this activated the Save button - but I did not add any photos. then I scrolled and the Save button activation reverted to unavailabe.  This is the production app on the production server.  Also Primary Photo is not being picked up in location display.  Please trace.   


Location Details - full screen display still shows random first photo.

Permissions Set up. 


>> Auth Issues
- On Reset Password - users will tap the "Reset Password" submit button. Lets kill sumbit  buttons until the user inputs.

- Reset Link in iOS took user out of iOS app sheet. 

- iOS tour took user to Webapp.

- Kill Tour replace with video

-- iOs UI needs to refresh on taps. 
- The Friends Request does not ungate friends the approver still needs to follow the person. 
- Map needs refreshing when users follow each other. 


- iOS Camera Dies on first launch. Permissions issues kill the camera repeatedly. 



- Site Survey Map

