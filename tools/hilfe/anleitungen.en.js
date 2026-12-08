// English texts of the help guides (smileapp.app/en/help, 2026-12-08). Same
// guides, same order, same steps and pictures as anleitungen.js -- only the
// words: cap = the captions of that step's pictures, in the same order.
// App words as they read in the English app (smile_en.arb).

const ui = (s) => `<b class="ui">${s}</b>`;

module.exports = {
  'erste-schritte': {
    role: "I'm setting up Smile", title: 'First steps: get the app and sign in',
    intro: 'Install Smile, sign in with your email address and create your profile. No password needed.',
    time: 'about 3 minutes', who: 'for everyone',
    need: ['An Android phone and your email address.'],
    steps: [
      { h: 'Install and open Smile', p: [`Get Smile from the <a href="https://play.google.com/store/apps/details?id=com.smile.smile_app">Play Store</a> and open it. Enter your email address and tap ${ui('Get code')}.`], cap: ['Signing in.'] },
      { h: 'Enter the code from the email', p: ['A few seconds later an email with a 6-digit code arrives. Type it in – done, you are signed in. No email? Check your spam folder or request the code again.'], cap: ['Next, Smile asks for your name.'] },
      { h: 'Name and profile picture', p: ['Enter the name the others should see. A profile picture is optional – without one, Smile shows your initials. You can change both any time.'], cap: ['Your initials appear straight away.'] },
      { h: 'A short introduction, then off you go', p: [`Three pages explain albums, Spaces and Frames. Then Smile asks how you want to start: ${ui('I was invited')} if someone brought you in, or ${ui("I'm setting up Smile")} if you are creating a Space for your family.`], cap: ['The introduction.', 'Two ways to start.'] },
    ],
    tips: [
      `<b>Smile name:</b> Under ${ui('⋮ → Settings → Smile name')} you can pick a name like @anna.berger, so others find you more easily when inviting you.`,
      '<b>My card:</b> With a Smile name you get a card with a QR code and a link (smileapp.app/@…) to send around.',
      '<b>Why no password?</b> Each sign-in sends a fresh code by email. It is safe, and there is nothing to remember.',
    ],
    tipCap: ['My card with its QR code.'],
    fix: [
      '<b>No email:</b> check the spam folder and the address for typos, then request the code again.',
      '<b>“The code does not match”:</b> always use the code from the newest email – older ones no longer work.',
    ],
    next: ['Create a Space and albums', 'Accept an invitation'],
  },
  'space-und-alben': {
    role: "I'm setting up Smile", title: 'Create a Space and albums',
    intro: 'A Space is the home of your family (or club) in Smile. In it you create albums – “Holiday 2026” or “Birthdays”, for example.',
    time: 'about 2 minutes', who: 'for everyone creating a Space',
    steps: [
      { h: 'Create a Space', p: [`On the home screen tap ${ui("I'm setting up Smile")} – or later, under ${ui('Spaces')}, the plus. Enter a name such as “The Bergers” and tap ${ui('Create')}.`], cap: ['The name of the Space.'] },
      { h: 'Your Space page', p: [`You are now the <b>admin</b> of this Space. At the top are the three most important buttons: ${ui('Create album')}, ${ui('Connect a Frame')} and ${ui('Invite a co-admin')}.`], cap: ['The new Space, still empty.'] },
      { h: 'Create an album', p: [`Tap ${ui('Create album')}, enter a name and tap ${ui('Create')}. Create as many as you like – per occasion, per year, whatever suits you.`], cap: ['The first album in the Space.'] },
      { h: 'Details and cover picture', p: ['Open an album and tap its name at the top: there you can rename it, invite people and see who is in it. Tapping the album picture chooses a cover – without one, the album shows its newest photo.'], cap: ['The album details.', 'Where the cover should come from.'] },
    ],
    tips: [
      '<b>The home screen</b> lists all your albums like a chat list: the one with the newest photo is at the top.',
      '<b>Several Spaces</b> are no problem – one for the family and one for the club, for example.',
      '<b>Picture and name of the Space</b> can be changed via ⋮ at the top right of its page.',
    ],
    tipCap: ['The home screen with three albums.'],
    next: ['Invite the family', 'Connect a tablet as a Frame'],
  },
  einladen: {
    role: "I'm setting up Smile", title: 'Invite the family',
    intro: 'So the others can see and send photos, you invite them to an album. There are several ways – pick the easiest.',
    time: 'about 2 minutes per person', who: 'for admins, co-admins and anyone managing albums',
    steps: [
      { h: 'Tap Invite in the album', p: [`Open the album and tap ${ui('Invite')} at the top. People you already know in Smile are listed first – one tap and the invitation is on its way. The search box also finds people by their @Smile name.`], cap: ['All the ways to invite.', 'Paul still has to accept.'] },
      { h: 'Someone next to you: QR code', p: [`${ui('Show QR code')} opens a large code. Whoever scans it with their phone camera or in Smile is in the album <b>straight away</b>. The code is valid for 24 hours.`], cap: ['Scan it and you are in.'] },
      { h: 'Someone far away: send a link', p: [`${ui('Share invite link')} opens WhatsApp, SMS & co. with a ready-made message. Whoever opens the link asks to join – and you decide with ✓ or ✗. So nobody unknown gets in if the link is forwarded.`], cap: ['Lena would like to join – you decide.'] },
      { h: 'From your contacts', p: [`${ui('From contacts')} shows at the top who in your address book already has Smile, and everyone else below. People without Smile get a message with a link by SMS or WhatsApp.`], cap: ['Contacts with Smile come first.', 'Invite to Smile by SMS or WhatsApp.'] },
    ],
    tips: [
      '<b>Your contacts stay on your phone.</b> Smile only checks, encrypted, who is already in.',
      '<b>Managing people:</b> the album details (tap the name at the top) list everyone. Tapping a person shows their role and “Remove from album”.',
      `<b>${'Invite by email'}</b> works too – handy for people without WhatsApp.`,
    ],
    tipCap: ["A person's card in the album."],
    next: ['How the others accept', 'Co-admins and Frame admins'],
  },
  'frame-verbinden': {
    role: "I'm setting up Smile", title: 'Connect a tablet as a Frame',
    intro: "A Frame is a tablet that shows the photos from your albums as a photo frame – at Grandma's, in the kitchen or in the clubhouse. Here is how to connect one.",
    time: 'about 5 minutes', who: 'for admins and co-admins of a Space',
    need: [
      'Your phone with Smile – you are admin or co-admin of the Space (whoever created it is admin).',
      'An Android tablet – an older one is fine – with Smile from the Play Store. You do not sign in to Smile on the tablet.',
      'Wi-Fi where the Frame will stand, and a charging cable: the Frame runs all day.',
    ],
    steps: [
      { h: 'Create the Frame in the app', p: [`Tap ${ui('Spaces')} at the bottom and open your Space, “The Bergers” for example. At the top is the button ${ui('Connect a Frame')}; you also find it further down with the Frames.`], cap: ['Your Space page. No Frame yet.'] },
      { h: 'Give it a name and say who sits in front of it', p: [
        'Give the Frame a name everyone understands: “Living room”, “Kitchen” or “Grandma Hilde”. Below, choose how much can be done at the Frame itself: <b>Just watch</b> – no buttons, the photos simply play (ideal for grandparents); <b>Easy to use</b> – back, pause, next and a few extras; <b>Full control</b> – for anyone who also wants to change settings at the Frame.',
        'Don’t worry: this can be changed any time. And whatever you choose – from your phone you always have full control.'], cap: ['“Just watch” is selected.'] },
      { h: 'Show the QR code', p: [`Swipe down and tap ${ui('Another device')}. Your phone now shows a QR code and the same code to type in. Leave the phone like that – it is waiting for the tablet.`], cap: ['The code is valid for 15 minutes.'] },
      { h: 'Open Smile and scan the code', p: [
        `Open Smile on the tablet. No need to sign in: tap ${ui('Use this device as a Frame')} at the bottom.`,
        `The camera turns on. Hold the QR code from your phone in front of it – done. No camera, or it does not work? Tap ${ui('Type code')} and enter the eight characters shown on your phone.`], cap: ['At the bottom: “Use this device as a Frame”.', 'Hold the QR code inside the frame.', 'Or type the code.'] },
      { h: 'Connected!', p: ['As soon as the tablet has the code, your phone switches to the <b>remote control</b> of the new Frame by itself. The tablet shows “No photos yet” – it does not know yet which album to show.'], cap: ['The remote control of “Living room”.'] },
      { h: 'Put an album on the Frame', p: [`Under <b>Albums</b> tap ${ui('Add')} and choose an album, “Birthdays” for example. Seconds later the slideshow starts on the tablet. You can add several albums – tapping one shows it on the Frame at once.`], cap: ['“Birthdays” is playing.', 'On the tablet: the photos arrive.'] },
    ],
    tips: [
      '<b>Two months free:</b> the free trial of the Space starts with its first Frame. You see it on the Space page under Frame plan.',
      '<b>New photos arrive by themselves.</b> Whatever is sent to an album on the Frame appears there seconds later.',
      '<b>So nobody leaves the app by accident:</b> turn on “App pinning” in the Android settings of the tablet (on Samsung under Security) and pin Smile.',
      `<b>Your own phone as a Frame:</b> instead of “Another device” you can choose ${ui('This device')}. The device in your hand becomes the Frame – and you are signed out on it.`,
    ],
    tipCap: ['The trial in the Frame plan of your Space.'],
    fix: [
      '<b>“This code is not valid”:</b> codes are valid for 15 minutes. Go back on your phone and tap “Another device” again – you get a new one.',
      '<b>The camera does not recognise the QR code:</b> hold the phone a little further away, turn up its brightness – or simply “Type code”.',
      `<b>The Frame is offline later:</b> check the tablet's Wi-Fi. In the remote control, ⋮ offers ${ui('Reconnect Frame')} if the tablet has to be set up again – albums and settings are kept.`,
    ],
    next: ['Control the Frame from afar', 'Control levels and child lock', 'Invite the family'],
  },
  fernbedienung: {
    role: "I'm setting up Smile", title: 'Control the Frame from afar',
    intro: 'From your phone you decide what plays on the Frame – whether you are sitting next to it or hundreds of kilometres away.',
    time: 'as needed', who: 'for admins, co-admins and Frame admins',
    steps: [
      { h: 'All Frames at a glance', p: [`Under ${ui('Frames')} at the bottom you see all your Frames: online or not, which album is playing, with buttons for sound and ${ui('Switch album')}. A switched-off Frame is listed at the very bottom.`], cap: ['Another album – with one tap.'] },
      { h: 'The remote control', p: [`Tap a Frame: its albums at the top (a tap shows one at once), below ${ui('Back')}, ${ui('Pause')}, ${ui('Next')} and ${ui('Play the newest 20 photos')} – handy after a party.`], cap: ['The remote control of “Living room”.'] },
      { h: 'See what the Frame shows', p: [`${ui('Watch live')} shows you the picture currently on the Frame. The Frame shows in small letters who is watching – so nobody feels observed. It ends by itself after 5 minutes.`], cap: ['Live: what the Frame shows right now.'] },
      { h: 'Playback settings', p: [`Via ⋮ → ${ui('Playback')} you set what plays (one album, all in turn, the latest, favorites only), the order, how long each photo stays, whether videos play – and <b>quiet hours</b>, when the screen stays dark.`], cap: ['Playback.', 'Quiet hours from 10 pm to 7 am.'] },
    ],
    tips: [
      `<b>Show one particular photo:</b> open a photo in an album that is on the Frame and tap ${ui('Show on Frame')} at the bottom. The Frame shows it straight away – nice while you are on the phone about it.`,
      '<b>The app can always do everything.</b> What the person in front of the Frame may do is set with the control levels.',
    ],
    tipCap: ['Show on Frame.'],
    next: ['Control levels and child lock', 'Setting up the Frame well'],
  },
  bedienstufen: {
    role: "I'm setting up Smile", title: 'Control levels and child lock',
    intro: 'How much can be done directly at the Frame is set in five levels. For children there is also a lock with a code.',
    time: 'about 2 minutes', who: 'for admins, co-admins and Frame admins',
    steps: [
      { h: 'Open the Frame controls', p: [`In the remote control via ⋮ → ${ui('Controls on the Frame')}. The levels: <b>1 Just watch</b> (no buttons), <b>2 Browse</b>, <b>3 Simple</b>, <b>4 Comfort</b> and <b>5 Full control</b>.`], cap: ['The five levels.'] },
      { h: 'What it looks like on the Frame', p: ['On the Frame a <b>long press</b> on the picture shows the allowed buttons. With “Simple” these are back, pause, next, newest and keep; with “Full control” also album, overview, duration, captions and settings.'], cap: ['Level 3: Simple.', 'Level 5: Full control.'] },
      { h: 'Allow buttons one by one', p: ['Further down you can turn each button on or off on its own. The level then reads “Custom”.'], cap: ['Next is turned off.'] },
      { h: 'Child lock with a code', p: [`Under ${ui('Child lock')} you set a 4-digit code. At the Frame a <b>long press on the clock at the top right</b> asks for the code: for two minutes all buttons are unlocked, then the Frame locks again by itself.`], cap: ['A code is set.', 'On the Frame: enter the code.'] },
    ],
    tips: [
      '<b>Tap to pause</b> works at every level, even “Just watch”: one tap holds the photo, another tap carries on.',
      '<b>For grandparents</b> “Just watch” is usually right. You control everything from your phone anyway.',
    ],
    next: ['How to use the Frame', 'Control the Frame from afar'],
  },
  'co-admins': {
    role: "I'm setting up Smile", title: 'Co-admins and Frame admins',
    intro: 'You don’t have to do everything alone. Co-admins help manage the whole Space, Frame admins look after one particular Frame – parents in a child’s room, for example.',
    time: 'about 2 minutes', who: 'for admins of a Space',
    steps: [
      { h: 'Invite a co-admin', p: [`On your Space page ${ui('Invite a co-admin')}: by name, from contacts, by QR code or email. There is deliberately no forwardable link – co-admins can do almost everything.`], cap: ['Who should help manage?'] },
      { h: 'At once by QR code', p: ['If the person is next to you, show the QR code: whoever scans it is a co-admin at once. All other ways have to be accepted first.'], cap: ['Co-admin at once only by QR code in person.'] },
      { h: 'Managing co-admins', p: [`Under ${ui('Admins')} tap a person: ${ui('Make admin')} or ${ui('Remove as co-admin')}. With ${ui('Hand over admin')} at the very bottom you hand over the Space – you stay co-admin.`], cap: ['What you can do with a co-admin.'] },
      { h: 'A Frame admin for one Frame', p: [`In a Frame's remote control, ${ui('Invite a Frame admin')}. A Frame admin may control and set up this Frame (playback, control level, child lock), but not delete or rename it, change its picture or connect another device.`], cap: ['Frame admin of “Living room”.', 'What the Frame admin sees.'] },
    ],
    tips: [
      `<b>Let others create albums:</b> under ${ui('May create albums')} on the Space page you invite people who may create their own albums in your Space – without being co-admins.`,
    ],
    tipCap: ['May create albums.'],
    next: ['Trial, plan and voucher', 'Delete, trash, hand over a Space'],
  },
  abo: {
    role: "I'm setting up Smile", title: 'Trial, plan and voucher',
    intro: 'The app is free. For Frames there is a plan per Space – with two months free to try it out.',
    time: 'about 2 minutes', who: 'for admins of a Space',
    steps: [
      { h: 'The trial starts by itself', p: ['As soon as the first Frame is connected, the free two-month trial of your Space begins. You see it on the Space page under <b>Frame plan</b> – with the date it runs until. No payment details needed.'], cap: ['Trial in the Frame plan.'] },
      { h: 'Choose a plan', p: ['Tap the Frame plan: 1, 3 or 5 Frames, monthly or yearly (yearly gets you two months free). Payment is through Google Play. The plan covers the whole Space – members never pay.'], cap: ['The plans, monthly.', 'Yearly.'] },
      { h: 'Redeem a voucher', p: [`At the very bottom ${ui('Redeem voucher')}: type the code (upper or lower case and dashes don’t matter) or scan the QR code on the card. The voucher follows on from whatever is already running – no time is lost.`], cap: ['Redeem voucher.', 'Redeemed.'] },
    ],
    tips: [
      '<b>Without a plan the Frame does not go dark:</b> it keeps showing everything already on it. New photos arrive again once there is a plan.',
      '<b>Nothing is deleted</b> when a plan ends.',
      '<b>Cancelling</b> is done in Google Play under Subscriptions. Everything keeps working until the paid time ends; Smile then shows “cancelled”.',
    ],
    tipCap: ['Your current plan is highlighted.'],
    next: ['Connect a tablet as a Frame', 'Delete, trash, hand over a Space'],
  },
  aufraeumen: {
    role: "I'm setting up Smile", title: 'Delete, trash, hand over a Space',
    intro: 'Albums, Spaces and Frames can be deleted – and much of it restored within 30 days. Here is what works how.',
    time: 'as needed', who: 'for admins and co-admins',
    steps: [
      { h: 'Delete an album', p: [`Open the album, tap its name at the top and ${ui('Delete album')} at the very bottom. It disappears at once for everyone and from all Frames – but stays in the trash for 30 days.`], cap: ['The question before deleting.'] },
      { h: 'Restore from the trash', p: [`At the very bottom of the Space page: ${ui('Trash')}. Tap restore and everything comes back exactly as it was – people, shares, Frames and photos.`], cap: ['The trash.'] },
      { h: 'Delete a Space', p: [`At the very bottom of the Space page ${ui('Delete Space')} – only the admin may do this. A Space also stays in the trash for 30 days.`], cap: ['Delete Space?'] },
      { h: 'Delete or switch off a Frame', p: [`On the Frame's page (⋮ → ${ui('Settings & device')}) you have two options: ${ui('Switch off Frame')} – it shows nothing any more but can be switched on again any time. Or ${ui('Delete Frame')} – final, the tablet shows the connect screen again.`], cap: ['Delete Frame?'] },
    ],
    tips: [
      `<b>Hand over the Space:</b> with ${ui('Hand over admin')} someone else becomes admin, you stay co-admin.`,
      `<b>Delete your account</b> under ${ui('⋮ → Settings → Delete account')}. To be safe you type your email address there. <a href="../delete-account.html">More about it</a>.`,
    ],
    tipCap: ['Paul is admin now.'],
    next: ['Co-admins and Frame admins', 'Profile, language and account'],
  },
  'einladung-annehmen': {
    role: 'I was invited', title: 'Accept an invitation',
    intro: 'Someone wants you in an album? Depending on how the invitation arrives, it works like this:',
    time: 'a minute', who: 'for everyone who is invited',
    steps: [
      { h: 'As a link by WhatsApp, SMS or email', p: ['Tap the link. If you have Smile, the app opens; otherwise the link takes you to the Play Store – after installing and signing in it carries on by itself. This asks to join; as soon as the person agrees, the album is there.'], cap: ['Request sent.'] },
      { h: 'By your name', p: ['If someone invited you by name, you get a notification. Tap the <b>bell</b> at the top (News): under “Invitations” it is listed with ✓ and ✗. Tap ✓ and the album is in your list.'], cap: ['The invitation in News.', 'Accepted.'] },
      { h: 'By QR code', p: [`If someone shows you a QR code, scan it with your phone camera – or in Smile via ${ui('⋮ → Scan invitation')}. You are in the album straight away. If you only have a code like “K7P-2QX”, tap ${ui('Type code')} there.`], cap: ['Scan invitation.'] },
    ],
    tips: [
      `<b>New to Smile?</b> After signing in, tap ${ui('I was invited')} – it leads to the same page as “Scan invitation”.`,
      '<b>Afterwards</b> you see all photos of the album at once and can send your own.',
    ],
    tipCap: ['The album is there.'],
    next: ['Send photos and videos', 'Viewing albums and news'],
  },
  'fotos-schicken': {
    role: 'I was invited', title: 'Send photos and videos',
    intro: 'As easy as in a chat: pick photos, add a caption if you like, send. Everyone in the album sees them at once – and so does the Frame.',
    time: 'seconds', who: 'for everyone in the album',
    steps: [
      { h: 'Tap + in the album', p: ['Open the album and tap <b>+</b> at the bottom. Your gallery opens – pick one or more photos and videos.'], cap: ['Choose photos and videos.'] },
      { h: 'Add a caption and send', p: ['Before sending you see everything once more. Under each photo you can write a caption, such as “Grandma’s 80th birthday” – it appears in the album and on the Frame. Then tap send.'], cap: ['A caption for the first photo.', 'In the album at once.'] },
      { h: 'Take a photo directly', p: ['The camera above the + takes a photo or video directly for this album. The camera at the top of the home screen takes the picture first – then you choose the album.'], cap: ['Take a photo or video.', 'Send to …'] },
      { h: 'Share from other apps', p: ['In your gallery (or any other app) select photos, tap share and choose Smile. Then pick the album.'], cap: ['From the gallery to Smile.'] },
    ],
    tips: [
      '<b>No internet?</b> No problem: the photo gets a small clock and goes out by itself as soon as there is a connection again – even if Smile is closed by then.',
      '<b>Saving space:</b> photos and videos are made smaller before sending, as in WhatsApp. Under ⋮ → Settings → Sending videos you set the quality.',
    ],
    tipCap: ['The small clock: waiting for a connection.'],
    next: ['Viewing albums and news', 'Hide, delete, report'],
  },
  'alben-ansehen': {
    role: 'I was invited', title: 'Viewing albums and news',
    intro: 'How to browse the photos, start a slideshow and notice when something new arrives.',
    time: 'whenever you like', who: 'for everyone',
    steps: [
      { h: 'An album is like a chat', p: ['The newest is at the bottom. Your own photos are on the right, everyone else’s on the left with name and picture.'], cap: ['The album “Birthdays”.'] },
      { h: 'See a photo large', p: [`Tap a photo: it fills the screen, swipe for the next one. At the bottom: ${ui('Caption')}, ${ui('Delete')} (for your photos) and ${ui('More')} with “Share …” and “Save to phone”.`], cap: ['The photo full screen.', 'More: share or save.'] },
      { h: 'Slideshow on the phone', p: ['The slideshow sign at the top of the album plays all photos one after another – like on a Frame.'], cap: ['The slideshow.'] },
      { h: 'News', p: ['When someone sends photos you get a notification – several in a row are combined into one. The <b>bell</b> at the top gets a dot; it lists everything that happened, and a tap takes you there.'], cap: ['News.'] },
    ],
    tips: [
      '<b>Saved photos</b> end up in your gallery in the album “Smile”.',
      '<b>Rather no notifications?</b> Set that in the Android settings for Smile.',
    ],
    next: ['Hide, delete, report', 'Send photos and videos'],
  },
  'ausblenden-loeschen': {
    role: 'I was invited', title: 'Hide, delete, report',
    intro: 'A photo should go? You can hide it just for yourself, delete it completely (if it is yours) or report it if something is wrong.',
    time: 'seconds', who: 'for everyone',
    steps: [
      { h: 'Select photos', p: ['A <b>long press on a photo</b> selects it, as in WhatsApp. After that each tap selects or deselects another. Delete appears at the bottom.'], cap: ['One photo is selected.'] },
      { h: 'Delete for me or for everyone', p: [`${ui('Delete for me')} hides the photo only for you – bring it back via ⋮ → ${ui('Show hidden')}. ${ui('Delete for everyone')} removes it for good, for everyone and on all Frames; whoever sent it may do this (and whoever manages the album).`], cap: ['For everyone or just for me?', 'Hidden photos.'] },
      { h: 'Report a photo', p: [`Does a photo show something that is not okay? In full screen ${ui('More')} → ${ui('Report photo')}, choose a reason and send. The report goes confidentially to the Smile team – the sender does not find out who reported it.`], cap: ['The reasons for reporting.'] },
      { h: 'Leave an album', p: [`In the album details (tap the name at the top), at the very bottom ${ui('Leave album')}. You only get back in with a new invitation.`], cap: ['The album is gone.'] },
    ],
    next: ['Profile, language and account', 'Viewing albums and news'],
  },
  konto: {
    role: 'I was invited', title: 'Profile, language and account',
    intro: 'Everything about you is under ⋮ → Settings: name, picture, Smile name, language, help – and, if need be, deleting your account.',
    time: 'as needed', who: 'for everyone',
    steps: [
      { h: 'Settings', p: [`Tap ⋮ at the top right → ${ui('Settings')}. Tapping your picture or name changes them – everywhere you appear.`], cap: ['Settings.'] },
      { h: 'Language', p: [`Under ${ui('Language')} you choose Deutsch or English – or “Automatic”, and Smile speaks your phone's language. This applies to notifications too.`], cap: ['Language.'] },
      { h: 'Help & feedback', p: [`Something does not work, you have an idea or a question? ${ui('Help & feedback')} sends it straight to us – with a screenshot if you like. Before sending you see exactly what goes along.`], cap: ['Help & feedback.'] },
      { h: 'Delete account', p: [`At the very bottom ${ui('Delete account')}. So nobody deletes the wrong account by accident, you confirm by typing your email address. <a href="../delete-account.html">It also works without the app.</a>`], cap: ['Delete account?'] },
    ],
    tips: [
      '<b>About Smile</b> (at the very bottom of the settings) leads to the legal notice, <a href="../privacy.html">privacy</a> and <a href="../terms.html">terms of use</a>.',
    ],
    next: ['First steps', 'Hide, delete, report'],
  },
  'frame-bedienen': {
    role: 'On the Frame', title: 'How to use the Frame',
    intro: 'The Frame shows the photos by itself. Whoever sits in front of it has nothing to do – but, depending on the settings, can join in a little.',
    time: 'understood at once', who: 'for everyone in front of the Frame',
    steps: [
      { h: 'One tap pauses', p: ['A tap on the picture holds the photo so you can look at it in peace. Another tap and the slideshow carries on. After 10 minutes it carries on by itself. This always works, even with “Just watch”.'], cap: ['Paused.'] },
      { h: 'A long press shows buttons', p: ['If the family allows it, a <b>long press</b> shows big buttons: back, pause and next at the bottom, and at the side newest, keep, album, overview and duration, for example. After a short while they disappear again.'], cap: ['The buttons with “Simple”.'] },
      { h: 'Browse and pick an album', p: [`${ui('Overview')} shows all photos small – one tap and the slideshow continues from there. ${ui('Album')} picks another album, ${ui('Duration')} how long each photo stays.`], cap: ['Choose an album.'] },
      { h: 'New photos', p: ['When new photos arrive, a short chime sounds and a hint lights up at the bottom: “2 new photos from Lena”. A tap shows them at once.'], cap: ['New photos have arrived.'] },
    ],
    tips: [
      '<b>Nothing can break:</b> nothing can be deleted at the Frame. The family sets everything important in the app.',
      '<b>Child lock:</b> if a code is set, a long press on the clock at the top right with the code unlocks all buttons for two minutes.',
    ],
    next: ['Favorites and new photos', 'Control levels and child lock'],
  },
  lieblingsbilder: {
    role: 'On the Frame', title: 'Favorites and new photos',
    intro: 'Love a photo? On the Frame you keep it with the heart – and whoever sent it is happy to get the message.',
    time: 'seconds', who: 'for everyone',
    steps: [
      { h: 'Keep it on the Frame', p: [`Long press, then ${ui('Keep')}. The photo is now a favorite of this Frame and the button reads “Kept”. Whoever sent it gets a message.`], cap: ['Kept.'] },
      { h: 'Keep it in the app', p: [`Open a photo from an album that plays on a Frame and tap ${ui('Favorite')} at the bottom. In the remote control, ${ui('Favorites')} → ${ui('Add')} lets you mark photos from all the Frame's albums at once.`], cap: ['The heart is filled.', 'Add favorites.'] },
      { h: 'Show favorites only', p: [`In playback choose “Favorites” – or at the Frame (with “Full control”) ${ui('Favorites')}: a round with just the kept photos plays.`], cap: [] },
    ],
    tips: [
      '<b>On this day:</b> from the 3-Frame plan up, the Frame now and then shows photos taken exactly on this day one or more years ago – with the hint “On this day”.',
      '<b>New photos</b> are announced by the Frame with a chime and a glowing hint. Both can be turned off in the app.',
    ],
    tipCap: ['On this day.'],
    next: ['How to use the Frame', 'Control the Frame from afar'],
  },
  'frame-aufstellen': {
    role: 'On the Frame', title: 'Setting up the Frame well',
    intro: 'A few steps so the Frame runs reliably for years – even where nobody wants to deal with technology.',
    time: '10 minutes, once', who: 'for everyone setting up a Frame',
    steps: [
      { h: 'Power and Wi-Fi', p: ['The Frame runs all day: keep the tablet on its charger. Put it where the Wi-Fi is good – without a connection it keeps showing its photos but gets no new ones.'], cap: [] },
      { h: 'Pin Smile', p: ['So nobody ends up in other apps by accident: turn on “App pinning” in the Android settings (on Samsung under Security) and pin Smile. Unpinning takes a key combination – usually holding back and overview together.'], cap: [] },
      { h: 'Quiet hours and clock', p: [`In playback turn on <b>quiet hours</b>: at night the screen stays dark and saves power. With ${ui('Big clock with date')} the Frame shows time, weekday and date at the top right.`], cap: ['Quiet hours.', 'The big clock.'] },
      { h: 'Name and picture', p: [`Via ⋮ → ${ui('Change picture')} the Frame gets a picture so everyone recognises it in the list. On the Frame's page (⋮ → ${ui('Settings & device')}) you see battery, app version and device.`], cap: ['The Frame with its own picture.'] },
    ],
    fix: [
      `<b>The Frame is offline:</b> check Wi-Fi and power at the tablet. If that does not help, the remote control offers ${ui('Reconnect Frame')} via ⋮ – for the same or a new tablet. Albums and settings are kept.`,
      '<b>The tablet was restarted:</b> open Smile and pin it again. The Frame stays connected; there is nothing to pair again.',
    ],
    fixCap: ['Reconnect Frame.'],
    next: ['Connect a tablet as a Frame', 'How to use the Frame'],
  },
};
