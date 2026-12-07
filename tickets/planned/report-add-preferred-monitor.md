# AI Plan

Subject: add preferred monitor
JIRA: feat

Description:
Please use the current branch for this work

I would like to add a setting to the @Source/ChromeProfileSwitcher.spoon.  The
setting will be `preferredScreenName`.  There is a example of this in the 
@Source/AppLauncherSwitcher.spoon code.  When set, instead of opening the 
dialog window on the Screen that currently has the top-most window, it will 
open on the screen that matches the `preferredScreenName`, or fall back to the 
screen with the top-most window if the `preferredScreenName` is not currently
connected.



Implementation plan has been generated and saved to plans/implementation-plan-add-preferred-monitor.md
