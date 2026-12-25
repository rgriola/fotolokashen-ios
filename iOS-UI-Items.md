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

>>> Non UI Items <<<
- Create a Acfull circle dev envrionment with Image Kit.
- Use Demo accounts, photos and db. 
- Implement ClamAV for back end photo scanning.
- 