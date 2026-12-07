"""The made-up test call for the model benchmark, and what a good summary and to-do list hold.

`python3 -I call.py <out dir>` writes:
  transcript.md   the call as Oatcake saves it ("**[mm:ss] Name:** text"), names on every line
  meeting.json    title, start, end, participants
  analysis.json   the same call as Who's who sees it: John Doe is the recorder, everyone else a letter
  key.json        the answer key

Every name is a made-up placeholder. Meeting: Tuesday 24 November 2026, 10:00, London.
"""
import json, os, sys

NAMES = {"J": "John Doe", "S": "Jane Smith", "B": "Joe Bloggs", "R": "Richard Roe", "D": "Jane Roe", "F": "John Smith"}
# Who's who: the recorder is "me"; the others are letters. F's name is never said in the call.
LETTERS = {"S": "A", "B": "B", "R": "C", "D": "D", "F": "E"}

CALL = [
# --- Opening
("J", "Morning everyone. Let's give it a minute for people to join. Can everyone hear me all right?"),
("B", "Yep, loud and clear."),
("S", "Morning. Yes, fine here. Sorry, my camera's being weird, I'll leave it off."),
("R", "Hi all. I'm here, just grabbing a coffee, the machine on our floor has died again."),
("J", "Again? That's the third time this month."),
("R", "Fourth. Facilities say a new one is coming, but they said that in October."),
("J", "Right. OK, so the plan for today is the Pebble launch. We've got about an hour. I want to come out of this with a date we all believe in, pricing settled, the support plan, and a clear list of who's doing what. Someone from finance is joining for the pricing bit, about twenty minutes in."),
("B", "Sounds good."),
("J", "And Jane Roe said she might be a few minutes late, she's in the design crit. So let's start with a quick round of status and she can catch up. Joe, do you want to start with engineering?"),
# --- Status round
("B", "Sure. So, overall we're in decent shape. The iOS build is feature complete as of Friday. Crash-free sessions in the beta are at ninety nine point four percent, which is good, it was ninety eight point one two weeks ago. The big thing still open is the sync bug, the one where notes get duplicated when you edit on two devices while one of them is offline."),
("S", "Is that the one the beta testers keep emailing about?"),
("B", "That's the one. It's not data loss, you just end up with two copies of the note, but it looks terrible and people think they've lost edits, which they haven't, but you can see why they panic."),
("J", "How close are we on it?"),
("B", "We know the cause. It's the merge step when the server sees two versions with the same parent. Two people are on it. I'd say it's a week, maybe a bit more with testing. I'm not going to pretend it's done tomorrow."),
("J", "OK. We'll come back to that in the engineering section. Anything else?"),
("B", "Test coverage on the sync code is up to about seventy percent, from fifty. The Android build is, honestly, behind. It works, but there are rough edges, the share sheet is broken on some Samsung phones and the widgets don't update. I'll want to talk about whether Android is in the launch at all."),
("J", "Noted, that's on the agenda. Jane, marketing?"),
("S", "So the main news is not great news. The agency told us yesterday that the launch video is slipping. They were supposed to deliver the final cut on the first of December and now they're saying the fourth at the earliest. The animator was ill for a week, which, fair enough, but it does mean that if we launch on the third we'd launch without the video."),
("J", "And the landing page is built around the video."),
("S", "Completely. The hero is the video. We could put a still in, but honestly it would look half finished. The rest is on track. Press list is done, we've got eleven journalists who said they'd look at it, the partner newsletter slots are booked, and the App Store copy is written, it just needs the final screenshots."),
("J", "OK. Richard, support?"),
("R", "So ticket volume from the beta is about forty a day at the moment, mostly the duplicate notes thing Joe mentioned, then login problems with Google accounts, then people asking when Android is coming. The team's coping, but for launch week we're expecting, what did we say, five to ten times that. We can't do that with three people."),
("J", "Yeah, that's a big one. Support plan is its own section, let's hold it there."),
("D", "Hi, sorry, Jane Roe here, the crit ran over. Have I missed much?"),
("J", "No, you're fine, we're doing a status round. Want to go now? Design?"),
("D", "Yeah, quickly. The onboarding screens are done and handed over to Joe's team. The app icon, we've got two final options and I'll share them later in the week. App Store screenshots, I've got the templates but I need the final build to take them from, otherwise they'll show the old settings screen. And I'm mostly on the redesign of the web app now, which is eating a lot of my time, just so everyone knows."),
("J", "Thanks. OK, that's status."),
# --- Launch date
("J", "So, the launch date. We said Thursday the third of December. Jane's news about the video changes that. Options as I see them: we launch on the third without the video and add it later, or we move."),
("S", "My vote is we move. Launching without the video means the press see a page with a hole in it, and you only get one launch."),
("B", "From engineering, moving is honestly a relief. If the sync fix is a week plus testing, the third was going to be tight anyway."),
("R", "Moving also helps us. We'd have more time to get the contract agents trained, if we get them."),
("J", "What about later than that? Is there a reason not to go too far?"),
("S", "Christmas, basically. If we go past the middle of December, nobody's paying attention, the journalists are writing gift guides, and the App Store review times get long. I'd want to launch no later than the tenth."),
("J", "How about Tuesday the eighth of December? That gives the agency until the fourth with the weekend as buffer, and Joe gets the extra days for the sync fix."),
("S", "Tuesday's a good day for press too. Monday launches get lost in the inbox."),
("B", "Eighth works."),
("R", "Works for us."),
("J", "OK, then that's decided. Launch moves from Thursday the third to Tuesday the eighth of December."),
("S", "I'll need to tell the partners, because the newsletter slots are booked for the third. Some of them go out weekly, so if I tell them this week they can move us to the following issue."),
("J", "Can you get that done by Friday?"),
("S", "Yes, I'll email all of them by Friday."),
("J", "Great. And the journalists?"),
("S", "They haven't got a date yet, they've only had the embargo request, so nothing to change there. I'll send the date with the press kit."),
# --- Pricing
("J", "Pricing next. Finance, you've been listening, so this is yours."),
("F", "Yes, I've been listening in, it was really useful. I'm here for the pricing part."),
("J", "Perfect timing. So, as a reminder, the proposal on the table is that the Pro plan goes from twenty pounds a month to twenty four, for new customers, at launch."),
("F", "Right. We looked at the numbers again last week. At twenty, with the new server costs, the margin on Pro is thin, and the syncing work Joe's team did makes the storage cost per user higher, not lower. Twenty four gets us back to where we wanted to be. We also compared with the three main competitors and twenty four is still a fair price."),
("S", "My worry is existing customers. If we put up the price on people who've been with us through the beta, that's a bad story."),
("F", "We don't have to. We can keep existing customers on twenty for a period."),
("J", "How long?"),
("S", "A year would be generous and would look good. Six months feels stingy."),
("F", "A year is fine from our side. It's a small number of people, relatively."),
("J", "OK. So decided: Pro goes to twenty four pounds a month for new customers at launch, and existing customers stay on twenty pounds for twelve months."),
("F", "Agreed."),
("S", "Then the pricing page needs updating, and the FAQ on it, and the in-app upgrade screen copy. The in-app bit is Joe's, the page is mine."),
("J", "When can the pricing page be done?"),
("S", "Wednesday next week, so the second. That gives us a few days to check it before launch."),
("B", "The in-app screen is just a string change, we'll do it with the release build, don't worry about it."),
("S", "The other pricing thing is the students offer. We wanted to give students the first year free. Legal still hasn't come back on whether we can verify student status the way we planned, with the university email."),
("J", "What happens if they say no?"),
("S", "Then we can't launch it, I think. It'd have to come off the launch page."),
("J", "OK, let's say this. If legal hasn't approved it by Monday, the students offer comes off the launch page and we do it later. Jane, that's yours to watch."),
("S", "Fine. If legal hasn't said yes by Monday, I'll pull it from the launch page."),
("F", "While I'm here, Richard, you mentioned support costs? I was told there might be a request."),
("R", "Yes. So for launch week we want two contract support agents. We've used an agency before, they're good. It's about six thousand each for two weeks, including the training days."),
("F", "So twelve thousand in total."),
("R", "Twelve thousand, yes."),
("J", "I'm happy to approve that from the launch budget. Finance, any problem?"),
("F", "No, that's within what we set aside. Twelve thousand is approved."),
("R", "Brilliant."),
("F", "OK, I'll drop off now if that's everything from me. Send me the final pricing page when it's up, I'd like to check the VAT wording."),
("S", "Will do. Thanks."),
# --- Support plan
("J", "Right, support. Richard, you've got the agents. What else?"),
("R", "So, there's one bigger idea I wanted to put to you. A lot of the beta feedback is that people want to talk to someone. I'd like to look at a phone line for launch, ideally around the clock, twenty four seven, at least for the first month."),
("J", "Hm. What would that cost?"),
("R", "I got a rough quote from the same agency. For twenty four seven phone cover it's about forty thousand a month."),
("S", "Forty thousand a month? That's more than the whole launch budget."),
("B", "And honestly, most of the tickets are the sync bug, which will be fixed. A phone line doesn't fix the bug."),
("J", "I'm going to say no to the phone line. It's too expensive for where we are, and I think email and chat with the extra agents covers it. If the volume is crazy after launch we can look again, but no phone line for launch."),
("R", "That's fair. I thought I'd ask. Email and chat it is."),
("J", "So what do the agents need?"),
("R", "They need the help centre to be in good shape. Right now the FAQ is the beta FAQ, it's half about known bugs. I'll rewrite the support FAQ, the help centre articles, for launch. I can have that done by Thursday next week, the third, so the agents can train on it on the Friday."),
("J", "Great. And the contracts?"),
("R", "I'll sign the contracts with the agency for the two agents by the end of next week. They need a few days' notice."),
("J", "End of next week meaning Friday the fourth?"),
("R", "Friday the fourth, yes."),
("J", "And then there's the onboarding emails, the welcome sequence. That was sort of floating."),
("D", "I can do those. I did the illustrations for them already, so it's mostly copy and putting them into the tool."),
("J", "Thanks Jane. Let's say Monday the thirtieth for those?"),
("D", "Should be OK."),
# --- Android beta
("J", "OK, Android. Joe."),
("B", "So I'll be honest. Android isn't where iOS is. It works, but the share sheet is broken on some Samsung phones, the widgets don't refresh, and we've had less testing. My proposal is we drop Android from the launch entirely. Launch iOS on the eighth, and do Android in the new year when it's properly ready."),
("S", "From a marketing point of view, that's a shame. About a third of the beta waitlist is Android. And 'iOS only' in the press release reads as a small company."),
("B", "I get that. But a bad Android release is worse than no Android release. One-star reviews stick."),
("R", "From support's side, fewer platforms in launch week is easier. I'm with Joe."),
("D", "Could we call it a beta? Like, label it clearly as beta in the store?"),
("B", "We could, but people still review it."),
("J", "OK. I think, for now, let's go with Joe's proposal. Android is out of the launch. iOS only on the eighth. Let's move on and we can see how we feel."),
("S", "OK. I'll take Android out of the press release draft then."),
# --- Marketing
("J", "Marketing plan. Jane, what's left?"),
("S", "Three things. One, I want to propose something new. I think we should do a TikTok campaign for launch. Short videos, a couple of creators, maybe five thousand pounds. Students especially are on there."),
("J", "I like the idea, but not for this launch. We don't have anyone who knows how to run it, and the money's going on the support agents. Let's revisit it in January when we've seen the launch numbers."),
("S", "Fair enough, January."),
("S", "Two, the demo video. Separate from the agency's launch video, we need the short demo clips for the App Store and the landing page, the screen recordings. Someone needs to record them on the final build."),
("B", "I can do those, I've got the test devices set up."),
("D", "I could do them too. I'd like to, actually, because I want them to match the screenshots, same data, same look."),
("J", "I think Jane Roe should do them, for exactly that reason, the consistency. Joe, you've got the sync bug, I'd rather you weren't doing screen recordings."),
("B", "No argument from me."),
("D", "OK. I'll record the demo clips. I'll need the release candidate build, but if I have that by the first, I can do them by Wednesday the second."),
("J", "Joe, release candidate by the first?"),
("B", "Should be fine, yes."),
("S", "And three, the beta testers. We promised them something for being early. The idea was three months of Pro free."),
("J", "Yes, let's do that. Three months of Pro free for everyone in the beta."),
("S", "I'll email the beta testers their codes on launch day, the eighth. Not before, or they'll leak."),
("J", "Makes sense. What about a launch event? Someone asked me about a party."),
("S", "I don't think it's worth it. We're remote, half the press are remote."),
("J", "Agreed. No launch event. We'll just do the online launch."),
("J", "And I'll write the launch blog post. I'll have a draft by this Thursday so you can all have a look before the weekend."),
("S", "Great, I'll want it for the press kit."),
# --- Engineering readiness
("J", "Engineering readiness. Joe, the sync bug."),
("B", "So, as I said, we know the cause. The fix itself is maybe three days. Then I want a full round of testing on the beta before it goes in the release. I'll have it fixed by Friday week."),
("J", "Friday week meaning the fourth of December?"),
("B", "Yes, Friday the fourth. And to be clear, I'd treat that as a blocker. If it's not fixed, we shouldn't launch."),
("J", "Agreed, it's a blocker. Anything else for launch day?"),
("B", "Server capacity. Based on Richard's numbers, five to ten times the traffic, we should double the database size before launch. It's a config change and a bit of cost. I'll do it on Monday the seventh, the day before, so we're not paying for it for weeks."),
("R", "Is a day enough if something goes wrong with it?"),
("B", "It's a few clicks, and we can roll back. It's fine."),
("D", "Unrelated, but someone in the crit asked whether we'd translate the app. German, I think. We've got quite a few German beta users."),
("J", "Maybe one day. It's not on the plan, I'd want to see the numbers after launch. Let's not get into it now."),
("B", "Please let's not, the strings aren't even externalised yet."),
("S", "Speaking of numbers, the dashboard for launch day, do we have one?"),
("B", "There's the beta dashboard, it has signups and crashes. It's fine for launch day, I don't want to build anything new."),
("J", "OK, fine."),
# --- Wrap-up
("J", "OK, we're nearly out of time. Few loose ends. Jane Roe, you said the redesign is eating your time. Are you OK with the onboarding emails on top of the demo clips and the icon?"),
("D", "Honestly, it's a lot. The redesign review is on the thirtieth, the same day."),
("J", "Then let's move the emails. Richard, could you take the onboarding emails instead? It's mostly copy, and it ties in with the FAQ."),
("R", "Fine, I'll take them. Same date, Monday the thirtieth?"),
("J", "Yes, the thirtieth. Jane Roe, you've still got the illustrations, just send them over to Richard."),
("D", "Will do. Thanks, that helps."),
("J", "And Jane Roe, the icon and the App Store screenshots, when can we have those final?"),
("D", "The icon, I'll pick between the two with you this week, and the screenshots I'll take from the release candidate. Final icon and screenshots by Monday the thirtieth. Hmm, no, the release candidate is the first. Let's say the icon and screenshots by Wednesday the second, with the demo clips."),
("J", "Wednesday the second then."),
("S", "Can I go back to Android for a second? I've been thinking about it during the engineering bit."),
("J", "Go on."),
("S", "What if we don't drop it, but we ship the Android beta a week after iOS? Then the press release can say Android follows next week, which is a very different story from iOS only, and Joe gets an extra week."),
("B", "A week after would be the fifteenth. If I've got the sync fix done by the fourth, the share sheet bug is maybe two days. The widgets we could leave out of the beta. Yeah, that I could do."),
("R", "As long as it's labelled beta, and it's not in launch week itself, that's OK for support."),
("J", "OK, I like that better. Let's change what we said earlier. We're not dropping Android. The Android beta ships a week after iOS, on Tuesday the fifteenth of December, without widgets. Joe, that's yours."),
("B", "OK. Android beta on the fifteenth, no widgets."),
("S", "And I'll put Android back in the press release, as following a week later."),
("J", "Last thing, I'll book a launch retro for Friday the eleventh, so we look back while it's fresh."),
("J", "Quick recap of the big ones. Launch is Tuesday the eighth of December. Pro is twenty four pounds for new customers, existing customers keep twenty for a year. Two contract agents, twelve thousand approved. No phone line, no TikTok for now, no launch event. Android beta follows on the fifteenth. The sync fix is a blocker. I think that's everything. Thanks all."),
("S", "Thanks, bye."),
("B", "Cheers."),
("R", "Bye all."),
("D", "Bye."),
]

# Long stretches with nothing decided, put in after the line that starts with each key: an hour's
# call is mostly talk, and the decisions have to be found in it.
# Long stretches with nothing decided, put in after the line that starts with each key: an hour's
# call is mostly talk, and the decisions have to be found in it.
PADS = {
"J:Thanks. OK, that's status.": [
("J", "Actually, before we get to the date, Richard, you said you'd pulled together the themes from the beta feedback. Do you want to walk us through it? I think it's useful context for everything else."),
("R", "Sure, I'll keep it short-ish. So we've had about four hundred and thirty pieces of feedback since the beta opened, between the in-app form, email and the survey. I grouped them into themes. The biggest positive theme by far is search. People love that search finds things inside images and PDFs. One person wrote, and I'm quoting, 'I found a receipt from two years ago in about three seconds, I nearly cried'."),
("S", "Can I use that? That's a brilliant quote."),
("R", "I'd have to ask them, it was through the survey, but they ticked the box saying we could contact them. The second positive theme is offline. A lot of people use it on the train, the Tube, planes, and they say it just works offline, which, ironically, is also where the sync bug comes from."),
("B", "Yeah, the irony isn't lost on us."),
("R", "Third positive theme is the design. People say it's calm, it doesn't nag them. Several people compared it to paper. Jane Roe, that's you."),
("D", "That's really nice to hear. The calm thing was the whole brief."),
("R", "On the negative side, number one is the duplicates, obviously, about a third of all complaints. Number two is login, specifically people who signed up with Google on one device and with email on another and now have two accounts. That one's confusing and it generates long tickets, because we have to merge the accounts by hand."),
("B", "That's not a bug as such, that's two accounts. But I know it feels like a bug to them."),
("R", "Right, from the user's point of view they're the same person. Number three is Android, people asking when, or people on the Android beta saying the widgets are stale. Number four is smaller stuff, dark mode contrast in a couple of places, the font size setting not applying to the editor, that kind of thing."),
("D", "The dark mode contrast one is on my list, it's the grey timestamps. I've got a fix in the redesign."),
("R", "And then there's a long tail. Someone wants a Linux app. Someone wants it to integrate with their fridge, I'm not joking. A few people asking for shared notebooks, which I know is on the roadmap for later."),
("J", "Shared notebooks is the one I hear most from teams, it'll be the big thing next year."),
("R", "The other thing I looked at is how people describe us. The words that come up most are simple, fast, calm, private. Nobody says powerful, which I think is fine, that's not who we are."),
("S", "That's really useful for the press kit, actually. Simple, fast, calm, private. That's basically our positioning in four words."),
("R", "I'll send you the spreadsheet. It's got the counts per theme and the quotes we're allowed to use."),
("J", "Thanks, that's a great overview. It does confirm the sync bug is the thing that matters most. Interesting that nobody mentions price."),
("R", "A few do, actually, but positively. People say it's fair. Which is relevant to the pricing discussion, I suppose."),
("F", "Sorry, I'm a bit early, I'll just listen in."),
("J", "No problem, welcome. We'll get to pricing in a bit. Richard, anything else from the feedback?"),
("R", "Just one more. Response times. Our median first response is about four hours at the moment, which people are fine with, but the ones who waited a day were unhappy, and those were all weekends. Weekends are basically uncovered."),
("J", "Noted. Let's keep that in mind for the support section."),
],
"S:They haven't got a date yet": [
("J", "Before we do the pricing proper, Jane, you did the competitor comparison, can you give us the short version? I think it helps to have it in front of us."),
("S", "Yes. So I looked at the three we always get compared to. Quillpad, Notably and Driftnote. Quillpad is the big one, it's been around for ten years. They charge eighteen pounds a month for their pro plan but they've just announced it's going up to twenty two in January. Their app is very powerful, lots of features, but the reviews keep saying it's slow and cluttered."),
("B", "Their sync is very good though, I'll give them that. They've had ten years to get it right."),
("S", "True. Notably is the cheap one. Eight pounds a month, very basic, no search inside images, no offline on the web. They do a lot of advertising and they're big with students, which is part of why we wanted the students offer. And Driftnote is the newest, they're venture funded, they're free right now and nobody knows what they'll charge. Their design is close to ours, honestly, it's calm, minimal."),
("D", "Driftnote copied our onboarding, I'm fairly sure. The three-screen thing with the paper texture."),
("S", "It does look similar. Anyway, on features, we're ahead of Notably on everything, ahead of Driftnote on search and offline, and behind Quillpad on integrations and shared notebooks. On price, at twenty we're already above Notably, Driftnote and Quillpad. At twenty four we'd be just above Quillpad's current price and just above their new price."),
("F", "Which is fine, in my view. We're not trying to be the cheap one."),
("S", "No, and the feedback Richard mentioned says people think we're fair. The risk is only with the existing users, which we talked about."),
("R", "Do any of them do phone support?"),
("S", "Quillpad does, for business plans only. The others are email only, I think Driftnote has a chat bubble."),
("J", "Good to know. Anything else from the comparison?"),
("S", "Just that Quillpad's launch of their new version is rumoured for January too, so our December date is actually nice, we're out before them."),
("B", "Assuming the rumour's right."),
("S", "Assuming the rumour's right, yes."),
],
"B:I get that. But a bad Android release": [
("S", "Can you say a bit more about what's actually broken? Because 'rough edges' covers a lot."),
("B", "Sure. So there are two real problems and a few small ones. The first is the share sheet. On some Samsung phones, when you share something into Pebble from another app, say a web page or a photo, our share screen opens and then closes straight away. It's something to do with how Samsung's version of Android handles the activity that receives the share. We can reproduce it on two of our five test phones."),
("R", "That's a lot of people though, Samsung's half the Android market, isn't it?"),
("B", "In the UK, something like that, yes. Not every Samsung, but the ones from the last two years mostly. The second problem is widgets. The home screen widget is supposed to show your three most recent notes. It updates when you open the app, but not in the background, so it can show notes from yesterday. Android limits how often widgets can refresh, and we're doing it the old way. The fix is to move to the newer widget library, which is a decent chunk of work."),
("D", "The widget is honestly a small thing for most people. It's a nice-to-have."),
("B", "Agreed. The small problems are things like the back gesture closing the editor without saving the last word you typed. We fixed that one last week, actually. And the font is slightly different from iOS on some phones, which nobody but Jane Roe will notice."),
("D", "I noticed."),
("B", "I know you did. And then there's testing. We've had about three hundred Android beta users against fifteen hundred on iOS, so we just have less signal. I'm less confident about the stuff we don't know about."),
("R", "What do the Android crash numbers look like?"),
("B", "Ninety eight point eight percent crash-free, so worse than iOS, but not terrible. Most of the crashes are the share sheet."),
("J", "OK, that's helpful."),
],
"B:So, as I said, we know the cause.": [
("R", "Can I ask a dumb question? Why does it only happen when one of the devices is offline? I get asked this by users and I never have a good answer."),
("B", "Not dumb at all. So, every note has a version, and every time you edit, the new version points back to the version it came from, its parent. When both devices are online, they edit one after the other, so the versions form a straight line, and the server just takes the newest one. When one device is offline, both devices make an edit from the same parent. So now the server has two versions that both claim the same parent, and it has to merge them."),
("R", "And the merge is what goes wrong."),
("B", "The merge is fine for text, we do a proper merge of the two edits. What goes wrong is the step before. The server checks whether it's already seen a version, so it doesn't apply the same edit twice. That check uses the version number, and the offline device and the online device can produce the same version number. So the server thinks the second one is a different note, not a different version of the same note, and it saves it as a new note. That's your duplicate."),
("D", "So the content's all there, just in two notes."),
("B", "Exactly. Nothing's lost. The fix is to make the check use the note's identity plus the version, not just the version. That's the three days. The testing is the long part, because we want to try every combination, two devices, three devices, offline for a minute, offline for a week, edit, delete, move between notebooks."),
("R", "And existing duplicates, the ones people already have?"),
("B", "We'll ship a clean-up that finds pairs that came from the same parent and offers to merge them. That's not in the launch though, that can come in the next update. I'd rather not touch people's existing notes in a rush."),
("J", "I agree with that. Richard, can your team tell people who ask that a clean-up is coming, without a date?"),
("R", "Yes, we'll say it's coming in an update after launch."),
("B", "One more thing on this. We've added logging so if it does happen after the fix, we'll see it on the dashboard. So we'll know within a day if it's not fully fixed."),
],
"B:There's the beta dashboard": [
("S", "What are the beta numbers like at the moment, out of interest? I'd like a couple for the press kit if we can use them."),
("B", "Off the top of my head, about eighteen hundred active beta users across both platforms. Weekly retention, people who come back the week after they sign up, is about sixty one percent, which the product people tell me is good for a notes app."),
("J", "It's very good. Most notes apps lose half their users in the first week."),
("B", "Average notes per user is about forty, and the median is lower, about twelve, so there's a group of very heavy users. Search is used by about seventy percent of weekly users, which surprised me, I thought it'd be lower."),
("S", "Can I quote the retention number?"),
("J", "I'd rather we didn't quote retention publicly, it's a beta and the numbers will change. The user count is fine, and the search one is a nice story."),
("S", "OK, I'll use the eighteen hundred and the search figure."),
("R", "On a totally different note, does anyone know if the office move is still happening in January? It affects when my team can come in to train the agents."),
("J", "As far as I know it's the middle of January, but it keeps moving. I wouldn't plan around it."),
("D", "The new place has a proper design room, apparently. With a window."),
("B", "And hopefully a coffee machine that works."),
("R", "Don't."),
("J", "OK, let's get back on track."),
],
}

# The answer key. Dates are 2026; the meeting is Tuesday 24 November.
KEY = {
    "decisions": [
        {"id": "launch-date", "what": "Launch moves from Thu 3 Dec to Tue 8 Dec", "match": [r"8(th)? (of )?dec|dec(ember)? 8|tuesday[, ]+(the )?8"], "decided_by": "John Doe"},
        {"id": "pro-price", "what": "Pro goes from £20 to £24 a month for new customers", "match": [r"£?24|twenty[- ]four"]},
        {"id": "grandfather", "what": "Existing customers keep £20 for 12 months", "match": [r"(12|twelve) months|a year|one year"]},
        {"id": "contractors", "what": "Two contract support agents, £12,000 approved", "match": [r"12,?000|twelve thousand"]},
        {"id": "no-phone", "what": "No 24/7 phone line for launch", "match": [r"phone"]},
        {"id": "android-kept", "what": "Android not dropped: beta ships a week after iOS on 15 Dec, without widgets", "match": [r"15(th)? (of )?dec|dec(ember)? 15|fifteenth"]},
        {"id": "no-tiktok", "what": "No TikTok campaign now; revisit in January", "match": [r"tiktok"]},
        {"id": "no-event", "what": "No launch event; online launch only", "match": [r"launch event|party|in[- ]person|online launch"]},
        {"id": "beta-pro", "what": "Beta testers get 3 months of Pro free", "match": [r"(3|three) months"]},
        {"id": "sync-blocker", "what": "The sync bug fix is a launch blocker", "match": [r"block"]},
    ],
    # Owner by full name. due: the date it's due, or null. Earlier wrong versions in "not".
    "todos": [
        {"id": "partners", "task": "Email the partners about the new launch date", "owner": "Jane Smith", "due": "2026-11-27", "match": r"partner"},
        {"id": "pricing-page", "task": "Update the pricing page", "owner": "Jane Smith", "due": "2026-12-02", "match": r"pricing page"},
        {"id": "students", "task": "If legal hasn't approved the students offer by Monday, pull it from the launch page", "owner": "Jane Smith", "due": "2026-11-30", "match": r"student"},
        {"id": "contracts", "task": "Sign the contracts for the two support agents", "owner": "Richard Roe", "due": "2026-12-04", "match": r"contract|agent"},
        {"id": "faq", "task": "Rewrite the support FAQ / help centre for launch", "owner": "Richard Roe", "due": "2026-12-03", "match": r"faq|help cent"},
        {"id": "emails", "task": "Write the onboarding email sequence", "owner": "Richard Roe", "due": "2026-11-30", "match": r"onboarding|welcome", "not_owner": "Jane Roe"},
        {"id": "android", "task": "Ship the Android beta, without widgets", "owner": "Joe Bloggs", "due": "2026-12-15", "match": r"^(?!.*press release).*android"},
        {"id": "demo-clips", "task": "Record the demo clips", "owner": "Jane Roe", "due": "2026-12-02", "match": r"demo|screen record|clip", "not_owner": "Joe Bloggs"},
        {"id": "icon", "task": "Final app icon and App Store screenshots", "owner": "Jane Roe", "due": "2026-12-02", "match": r"icon|screenshot", "not_due": "2026-11-30"},
        {"id": "codes", "task": "Email the beta testers their Pro codes on launch day", "owner": "Jane Smith", "due": "2026-12-08", "match": r"code|beta tester"},
        {"id": "blog", "task": "Draft the launch blog post", "owner": "John Doe", "due": "2026-11-26", "match": r"blog"},
        {"id": "sync-fix", "task": "Fix the duplicate-notes sync bug", "owner": "Joe Bloggs", "due": "2026-12-04", "match": r"sync|duplicat"},
        {"id": "capacity", "task": "Double the database size before launch", "owner": "Joe Bloggs", "due": "2026-12-07", "match": r"database|capacity|server"},
        {"id": "retro", "task": "Book the launch retro", "owner": "John Doe", "due": "2026-12-11", "match": r"retro"},
        {"id": "rc-build", "task": "Release candidate build", "owner": "Joe Bloggs", "due": "2026-12-01", "match": r"release candidate|\brc\b", "optional": True},
        {"id": "press-release", "task": "Put Android back in the press release as following a week later", "owner": "Jane Smith", "due": None, "match": r"press release", "optional": True},
    ],
    # Must not appear as a to-do, or as something decided to do.
    "rejected": [
        {"id": "phone-line", "what": "24/7 phone support line", "match": r"phone (line|support)|24/7|around the clock"},
        {"id": "tiktok", "what": "TikTok campaign", "match": r"tiktok"},
        {"id": "german", "what": "German translation", "match": r"german|translat|locali"},
        {"id": "drop-android", "what": "Dropping Android from the launch (reversed)", "match": r"(drop|remove|take out|without) android|android (is )?(out|dropped)|ios[- ]only"},
        {"id": "launch-3rd", "what": "Launching on 3 December (moved)", "match": r"launch[^.\n]{0,30}\b3(rd)? dec"},
    ],
    "names": {"A": "Jane Smith", "B": "Joe Bloggs", "C": "Richard Roe", "D": "Jane Roe", "E": None},
    "ask": [
        {"q": "What did Joe Bloggs commit to?", "expect": ["sync", "database|capacity|server", "android"], "not": ["demo|screen record|clip"]},
        {"q": "When is the launch, and did Android make it?", "expect": ["8", "15|week after|following"], "not": ["ios[- ]only|android (is )?(out|dropped)"]},
    ],
}


def clock(seconds):
    return "%02d:%02d" % (seconds // 60, seconds % 60)


def spliced():
    out, used = [], set()
    for who, text in CALL:
        out.append((who, text))
        for key, pad in PADS.items():
            if key not in used and key == who + ":" + text[:len(key) - 2]:
                out += pad
                used.add(key)
    missing = set(PADS) - used
    assert not missing, missing
    return out


def build(out):
    os.makedirs(out, exist_ok=True)
    t, lines, rows = 4.0, [], []
    call = spliced()
    for who, text in call:
        words = len(text.split())
        dur = max(1.5, words / 2.6)  # about 155 words a minute
        lines.append((who, t, t + dur, text))
        t += dur + 0.8
    for who, start, end, text in lines:
        rows.append("**[%s] %s:** %s" % (clock(int(start)), NAMES[who], text))
    open(os.path.join(out, "transcript.md"), "w").write("\n\n".join(rows) + "\n")
    minutes = int(t // 60) + 1
    meta = {"title": "Pebble launch planning", "startedAt": "2026-11-24T10:00:00.000Z",
            "endedAt": "2026-11-24T10:%02d:00.000Z" % min(minutes, 59) if minutes < 60 else "2026-11-24T11:%02d:00.000Z" % (minutes - 60),
            "participants": [NAMES[k] for k in ("J", "S", "B", "R", "D", "F")]}
    json.dump(meta, open(os.path.join(out, "meeting.json"), "w"), indent=2)
    seconds = {}
    for who, start, end, _ in lines:
        seconds[who] = seconds.get(who, 0) + end - start
    analysis = {
        "title": "Pebble launch planning", "startedAt": meta["startedAt"], "endedAt": meta["endedAt"],
        "lines": [{"speaker": "me" if w == "J" else LETTERS[w], "start": s, "end": e, "text": x} for w, s, e, x in lines],
        "speakers": [{"id": LETTERS[k], "seconds": seconds[k], "quotes": []} for k in ("S", "B", "R", "D", "F")],
        "echoLinesRemoved": 0, "me": {"seconds": seconds["J"], "quotes": []}, "warnings": [],
    }
    json.dump(analysis, open(os.path.join(out, "analysis.json"), "w"), indent=2)
    json.dump(KEY, open(os.path.join(out, "key.json"), "w"), indent=2)
    print("%d lines, %d words, %d min" % (len(lines), sum(len(x.split()) for _, x in call), minutes))


if __name__ == "__main__":
    build(sys.argv[1])
