The folder contains a basic Xcode multi platform project. I want to use this as the starting point for a simple Checklist application.

- The app runs on macOS, iOS and iPadOS
- The app stores data locally and with CloudKit

Templates
- The app offer to create templates for checklists
- Each template offers creation of multiple actions to beerformed.
The actions are separated in 
- check with a description and a "pass" vs. "failed" toggle
- checks with a description and a text to be entered
- checks with a description and date to be entered. 
- once a template is creaeted it is listed in a list of created templates

Users
- The app offers a simple user management where each user has:
- a display name
- a full name

Checklists
- A user can create a checklist from a template
- The particular user is entered in the checklist as responsible
- The user can give the concrete checklist a title and description
- Each line item can be opened to enter text, or a date or select the toggle, depending on the configuration of the check
- Once all ckeck are resolved, the checklist is marked as done

History
- Done checklists are displayed as a list
- The user can open the checklist to see the execution results


Languages
- The UI supports english and german language
- Default language in the UI is german
- Settings are offered in the app. the first item there is a dropdown to change the UI between english and german


