#!/bin/bash
echo "Forcing LaunchServices to re-register URL schemes..."
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted ~/Library/Developer/Xcode/DerivedData/GitHubPRMenuBar-awppstjagpvzwybmwhyxiagazbht/Build/Products/Release/GitHubPRMenuBar.app
echo "Done! Try the URL scheme test again."
