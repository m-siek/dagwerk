The folder contains a basic Xcode multi platform project. I want to use this as the starting point for a simple Checklist application.

- The app runs on macOS, iOS and iPadOS
- The app stores data locally and with CloudKit

**Checklist Templates**
- The app offer to create templates for checklists
- Each template offers creation of multiple actions to beerformed.
The actions are separated in 
- check with a description and a "pass" vs. "failed" toggle
- checks with a description and a text to be entered
- checks with a description and date to be entered. 
- once a template is creaeted it is listed in a list of created templates

**Users**
- The app offers a simple user management where each user has:
- a display name
- a full name

**Checklists**
- A user can create a checklist from a template
- The particular user is entered in the checklist as responsible
- The user can give the concrete checklist a title and description
- Each line item can be opened to enter text, or a date or select the toggle, depending on the configuration of the check
- Once all ckeck are resolved, the checklist is marked as done

**History**
- Done checklists are displayed as a list
- The user can open the checklist to see the execution results

**Perstistence**
- The data is stored in iCloud
- The data is stored locally on the device as well. Offline work is supported.

**Languages**
- The UI supports english and german language
- Default language in the UI is german
- Settings are offered in the app. the first item there is a dropdown to change the UI between english and german


**Item templating**
- In a created checklist (that is created from a template) the user will be able to create check items on the fly on top of the check items that come from the checklist template.

- Those on the fly check items shall be selected from a list of ckeck item templates.

- A check item template has a list of fields where the field has a label and a data type (text, date, yes/no) toggle.

Use case:
Think about a checklist where the user will review a list of goods that are delivered from a vendor.   
For each good, i need to configure fields like:
SKU, best before date, production date, toggle whether the good is as expected, amout, weight
(Those are samples. It must be possible to configure the fields)

**User management**
Finally the App will run (mostly) on an iPad or a mac with one account that is used by all users of our app.

So, i need a user management for the app
On user creation and modification, it is possible to specify whether the user is an admin or a regular user.
A password for the user can be set.
The app presents a login dialog where you can enter your user name and password.
The user may change his/her own password.
An admin user may reset (change) the password of other user but will never see the password of other users

An admin user may also delete a processed checklist. A regular user is not allowed to.
