-- Offline, device-local release notices. Append a strictly increasing id for
-- each published update with notes, even if the public version is unchanged.
-- Keep previous entries so skipped updates can be read together.
local M = {}
M.setting = 'flipside_whats_new_ack_release'
M.categories = {
    {'features', 'New features'}, {'improvements', 'Improvements'},
    {'interface', 'Interface'}, {'performance', 'Performance & stability'},
    {'fixes', 'Bug fixes'}, {'compatibility', 'Compatibility'},
}
-- Each feature has a short title, plain English description and actual steps.
-- Optional diagrams use native, monochrome widgets; no external assets/downloads.
-- Consolidated user-facing 2.1.0 update notice.
-- ID 77 supersedes IDs 60-64; the saved acknowledgement is not reset.
M.releases = {{id=77, version='2.1.0', sections={
    features={
        {title='Word statistics', text='See how well you remember a word in the current review mode. You do not need to leave the flashcard. This works with meanings from AI, a dictionary, or ones you added yourself.\n\nAccuracy: the percentage of saved answers you got right. Correct: right answers. Wrong: wrong answers. Reviews: all saved answers for this mode. Undone or reset answers are not counted.\nStreak: right answers in a row, even on the same day.\nMastery: progress toward five correct reviews on different days, at least 20 hours apart. Extra right answers on the same day do not increase Mastery. A wrong answer resets Streak and Mastery to zero. Mastery alone does not mean Learned.\nLast review: the date of your last saved answer. Never means no saved answers for this mode. The marks show up to ten recent answers, oldest to newest: a check for right, a cross for wrong.\nN/A means no reviews yet. 0% means every saved answer was wrong. Practice and immediate CRAM retries do not count as saved scheduled reviews.',
            steps={'Open a flashcard and show a saved meaning.', 'Tap only the word at the top, not the meaning, number or gear.', 'Read the results. Swipe left or right inside the pop-up if there are more pages.', 'Tap outside to return to the meaning card. Viewing results does not count as a review.'},
            diagram={'Saved meaning card (examples)\nAI: petals  |  noun\nDictionary: petals\nManual: petals', 'Tap only petals', 'Word statistics (example)\nSentence Card  |  Learning\n75% Accuracy\nCorrect 3  |  Wrong 1  |  Reviews 4\nStreak 3  |  Mastery 2/5\nLast review · 05/12/2026\n×  ✓  ✓  ✓', 'Tap outside to return to the meaning card'}},
        {title='Compare review modes', text='Compare Meaning Recall, Contextual Retrieval, Sentence Card and Adaptive for one word. Only modes with recorded answers appear in Review Comparison. You need at least two modes with answers and enough room on your screen. Two or three appear side by side. Four appear in two rows of two.\n\nCompare Accuracy, Reviews, Streak and Mastery. The dark bar shows the share of right answers. The five small blocks show Mastery. Check the number of reviews too: 100% from two answers tells you less than 100% from twenty.\n\nAdaptive uses recent results to switch between Meaning Recall and Contextual Retrieval when the word has a usable sentence. New saved answers count toward Adaptive, not the two separate modes in this pop-up. Each answer counts once. Older answers may not have a separate Adaptive record. Answers with no known mode stay in your overall history, not in this comparison.',
            steps={'Review the same word in two or more modes, not in Practice.', 'Show any saved meaning and tap only the word at the top. You start on the current mode, even if it has no reviews yet.', 'Swipe left or right inside the pop-up, or tap the mode name to go to the next page. If available, Review Comparison is the last page.', 'From the first page, swipe right to go straight to the last page. Swipe left from the last page to return to the first.', 'Compare the results. Tap outside to return to the meaning card.'},
            diagram={'Word statistics (example)\nMeaning Recall\n100% Accuracy\n●  ○  ○  ○  ○', 'Swipe right from the first page\n(or swipe left through the modes)', 'Review Comparison (example)\nMeaning Recall\n100%  |  Reviews · 2\nStreak · 2  |  Mastery 2/5\nContextual Retrieval\n50%  |  Reviews · 2\nStreak · 1  |  Mastery 1/5\nSentence Card\n75%  |  Reviews · 4\nStreak · 3  |  Mastery 3/5\nAdaptive\n67%  |  Reviews · 3\nStreak · 1  |  Mastery 1/5\n○  ○  ○  ○  ●', 'Four modes appear in a 2 × 2 grid.\nExample values only. Tap outside to close.'}},
        {title='Learning status', text='Word statistics shows progress in each review mode. Card Status uses all saved answers for the word. The two statuses can be different.\n\nLearned: at least 8 reviews, 5 correct reviews on different days (at least 20 hours apart, with no wrong answer between them), and at least 80% right overall or in the most recent 5 to 10 answers. Mastery 5/5 alone is not enough.\nLearning: you have saved reviews but do not meet the other rules yet.\nNeeds relearning: a word you had learned now has 2 wrong answers in a row or 3 wrong answers in its last 5 reviews. One wrong answer with no other recent mistakes does not remove Learned status. Meet the Learned rules again to recover.\nDifficult: not Learned or Needs relearning, with at least 5 reviews and frequent mistakes. At least 3 wrong answers and 60% wrong overall, or 3 wrong answers in the last 5 reviews.\nNot reviewed: no answers in this history. You may have reviewed the word in another mode or reset its history.\n\nThese labels can change as you review. Older history may need new spaced reviews to qualify as Learned again. Only saved scheduled reviews count.',
            steps={'Show a saved meaning on a flashcard and tap the word to open Word statistics.', 'Read the status on the right side of the gray header.', 'Swipe to another mode, if available, to see its own status.'},
            diagram={'Word statistics (example)\nSentence Card  |  Learning\n4 reviews  |  75% Accuracy\nMastery 2/5', 'Card Status uses overall history.\nA mode can have a different status.'}},
        {title='Longer review history', text='The 90-day and 365-day views are new. You can see Reviews, Accuracy and Study time for longer periods. The 7-day and 30-day views are still available. All four show your overall history, not just one review mode.',
            steps={'Open the FlipSide menu and tap Statistics.', 'Swipe left or right inside Statistics to the second page.', 'Tap Last 7 + 30 days at the bottom to switch to Last 90 + 365 days. Tap the same label again to go back.'},
            diagram={'STATISTICS  (page 2)\nLAST 7 DAYS\nLAST 30 DAYS\nLast 7 + 30 days\n○  ●','Tap Last 7 + 30 days','STATISTICS  (page 2)\nLAST 90 DAYS\nLAST 365 DAYS\nLast 90 + 365 days\n○  ●'}},
        {title='Update notes', text='Read what changed after an update. Open only the topics you want to read.',
            steps={"Open the FlipSide menu and tap What's new.", 'Tap a category or title to show or hide its details.', 'Swipe up or down to read more. Tap the icon at the top right for full screen; tap it again to return.', "Tap Don't show again to hide the notice until the next update."},
            diagram={"What's new",'New features','Tap a title','How to use'}},
    },
    improvements={
        {title='All-new Statistics', text='The whole Statistics screen has a new design. Rounded boxes, clear headings and larger numbers make your progress easier to read. Each period shows Reviews (total answers), Accuracy (share of right answers) and Study time. A check mark means right; a cross means wrong.\n\nPage 1 shows Today and All time. Page 2 shows your history across all review modes.',
            steps={'Open the FlipSide menu and tap Statistics.', 'On page 1, tap Model: All models. Keep tapping the model label to switch modes. Only page 1 changes.', "Tap Today's schedule to see review times for all cards, not just the selected mode.", 'Swipe left or right inside Statistics to switch pages. The filled dot shows the current page.', 'On the second page, tap LEARNING ANALYSIS to see your learning progress and word lists.', 'If up and down arrows appear with a page number, swipe up or down to see more.'},
            diagram={'STATISTICS  (page 1)\nTODAY\nReviews  |  Accuracy  |  Study time\nALL TIME\nReviews  |  Accuracy  |  Study time\nToday\'s schedule\nModel: All models\n●  ○', 'Swipe left or right inside Statistics', 'STATISTICS  (page 2)\nLAST 7 DAYS\nReviews  |  Accuracy  |  Study time\nLAST 30 DAYS\nReviews  |  Accuracy  |  Study time\nLEARNING ANALYSIS\nLast 7 + 30 days\n○  ●'}},
        {title='Card Status and word lists', text='Learning Analysis has a redesigned Card Status screen. Each box counts words, not answers. Each word belongs to one group based on its overall history. See Learning status for the rules. Lists are in alphabetical order.\n\nACCURACY shows right answers out of total answers (3/4, for example). The dark bar shows the share you got right. For a word with no reviews, the list shows N/A without a bar.\n\nTap a word for its overall results. See Word statistics for what the numbers mean. Reset reviews clears the chosen part of the learning history but keeps the word, its review dates and Activity Stats. Delete word… removes the word from FlipSide. Both actions ask for confirmation.',
            steps={'Open the FlipSide menu and tap Statistics. Swipe left or right to the second page.', 'Tap LEARNING ANALYSIS to open CARD STATUS.', 'Tap a status box to list its words. An empty group shows a message.', 'Swipe left or right or use the arrows for more pages. Tap the page number to jump to a page.', 'Tap a word to open its details. Tap Review accuracy for more results.', 'Tap outside the details to return to the same list page. Tap outside the list to return to Card Status.'},
            diagram={'STATISTICS  (page 2)\nLEARNING ANALYSIS', 'Tap LEARNING ANALYSIS', 'CARD STATUS (example)\nLEARNING PROGRESS\n1 Learned  |  1 Learning\nREVIEW STATUS\n1 Needs relearning\n1 Difficult  |  1 Not reviewed', 'Tap Learning, then petals', 'LEARNING\n1 card\nWORD  |  ACCURACY\npetals  |  3/4\n«  ‹  1 / 1  ›  »', 'petals (example)\nLEARNING\n75% Accuracy\nCorrect 3  |  Wrong 1\nTotal reviews 4\nLEARNING PROGRESS\nStreak 3  |  Mastery 2/5\nLast review · 05/12/2026\n×  ✓  ✓  ✓\nReview accuracy\nReset reviews  |  Delete word…', 'NOT REVIEWED (example)\n1 card\nWORD  |  ACCURACY\nbud  |  N/A\nNo bar until there are reviews.'}},
        {title='Study time on both devices', text='Study time can now be shared between devices with your saved review history. Each device keeps its own time. Sync adds saved time from both without adding the same record again. Older time records copied between devices may overlap. Time that was never recorded cannot be recovered.\n\nUse the same update and the same Statistics cloud account and folder on both devices. Opening Statistics does not start sync.',
            steps={'Back up your data, then update FlipSide on both devices.', 'On each device, open the FlipSide menu, then Setup, Sync, Sync settings and Statistics. Tap Cloud folder and select the same cloud account and folder on both devices.', 'Tap Sync now on the first device. After success, sync the second device. Sync the first device again.', 'Check Study time for the same period and mode on both devices. New study time may make the numbers differ again.'},
            diagram={'Setup  ›  Sync\nSync settings  ›  Statistics', 'Statistics sync\nCloud folder\nSync now\nBack', 'Example: before sync\nDevice A: 20 min\nDevice B: 10 min', 'Sync A  →  Sync B  →  Sync A\nAll models · All time\nDevice A: 30 min\nDevice B: 30 min\nSync again: still 30 min\nExample: no new or overlapping time.'}},
        {title='Clearer review calendar and schedule', text='Review Calendar has larger numbers and clearer labels. It shows study days, not answer accuracy. Current streak and Longest streak count study days. Rest days do not break a streak. A check means Studied, a cross means Missed and a dash means Rest. A blank day may be in the future, unfinished or unknown. Week and Year show study consistency. A ~ before a monthly percentage means some past days are unknown.\n\nToday\'s schedule has a new grid. It shows all saved cards, cards due today (including overdue cards), and cards due now or overdue. Morning, Afternoon and Night count only cards due later today. It includes all books and modes. Viewing the schedule does not change review dates.',
            steps={'Open the FlipSide menu and tap Review calendar. It opens in Month view.', 'Tap Week, Month or Year. Use the date arrows to move. In Year, tap a month to open it.', 'Tap a date to see its status and the number of recorded reviews, if available. Tap outside to close the date details and return to the calendar. Tap outside the calendar to close it.', 'To see review times instead, open Statistics and tap Today\'s schedule on the first page.', 'Tap Exact review times if shown. Use the arrows or swipe for more times. This page appears only if cards are due later today.'},
            diagram={'REVIEW CALENDAR (example)\nWeek  |  Month  |  Year\n‹  December 2026  ›\n✓ Studied  |  × Missed\n— Rest  |  □ Future', 'Tap a date (example)\nDecember 05, 2026\nStatus: Studied ✓\nRecorded reviews: 3', 'STATISTICS (page 1)\nToday\'s schedule · 6 due ›', 'TODAY\'S REVIEW TIMES (example)\nREVIEW OVERVIEW\nSaved cards 43  |  Due today 6\nDue now / overdue 2\nBY TIME OF DAY\nMorning 2  |  Afternoon 1  |  Night 1\nExact review times ›', 'Tap Exact review times\nMORNING · 2 cards\n09:30    2 card(s)\nAFTERNOON · 1 cards\n14:15    1 card(s)\nNIGHT · 1 cards\n19:00    1 card(s)\nExample times only.'}},
    },
    interface={
        {title='Easier-to-read statistics', text='Statistics adapts to the FlipSide menu font and smaller screens. Review Calendar also uses larger day numbers and streak values when there is room.\n\nAn empty Statistics period has its own panel with No reviews yet and your study time, instead of empty score boxes. In Word statistics, N/A and 0% have different meanings (see Word statistics).',
            diagram={'STATISTICS (empty period)\nTODAY\nNo reviews yet\nStudy time · 0m 00s', 'CARD STATUS (example)\nWORD  |  ACCURACY\npetals  |  N/A\nNo accuracy bar', 'Word statistics (example)\n0% Accuracy\nCorrect 0  |  Wrong 2  |  Reviews 2'}},
        {title='Word statistics navigation', text='Page dots now stay below the results. Swipe inside the pop-up, not just on the title. The pages go in a circle. The four-mode Review Comparison can use a taller, centered panel when it fits. See Compare review modes for the full guide.',
            diagram={'First page\n●  ○  ○  ○  ○', 'Swipe right inside the pop-up', 'Last page (example)\nReview Comparison\n○  ○  ○  ○  ●', 'Swipe left to return to the first page'}},
        {title='Fixed pop-up positions', text='CRAM, Advance Today, Review Calendar and its day details stay in place when you drag them. Their buttons and normal navigation still work. This does not lock the position of every KOReader window. Tap outside to close. In the day details, tapping outside closes only the details. The calendar stays open.',
            diagram={'CRAM / Advance Today\nReview Calendar / Day details', 'Drag on the pop-up: its position stays fixed.', 'Tap a button to use it.\nTap outside to close.'}},
    },
    performance={
        {title='Safer opening and screen updates', text='FlipSide waits until it draws the first card screen and runs the screen update before accepting taps or swipes. Repeated taps cannot start another session while one is opening. If opening fails, FlipSide tries to close its unfinished windows and blocks input to any that cannot close. This helps prevent invisible cards from receiving taps.'},
    },
    fixes={
        {title='Statistics filters and totals', text='Previously, choosing a review mode could change totals on other Statistics pages. Now the filter changes only page 1. Page 2 always includes all modes. Saved statistics are checked and refreshed when review data changes.'},
        {title='Missing reviews and calendar dates', text='Some saved reviews or study dates could be missing, especially after sync. FlipSide now checks saved records and restores missing details when those records support them. Older history may not contain every answer.\n\nIn Review calendar, Recorded reviews counts confirmed answers. Estimated review records and Unlinked review records appear separately. Do not add these numbers to Recorded reviews. A studied day can appear even if its exact count is unknown. A day with no reliable record is not automatically marked Missed. Calendar sync stops if it cannot check and save the recovered history.',
            steps={'Open the FlipSide menu and tap Review calendar.', 'Tap a day you studied. Check Recorded reviews and any separate older-record messages.'},
            diagram={'Calendar day details (example)\nStatus: Studied ✓\nRecorded reviews: 3\nEstimated review records: 2\nUnlinked review records: 1', 'Only 3 reviews are confirmed.\nThe other numbers are not extra confirmed answers.'}},
        {title='Review counts after sync', text='Two answers can have the same time, even on one device. This made older records hard to match. New saved reviews have their own ID. Sync can keep different answers apart and count the same answer only once. Undo is shared for the matching review. Some older records cannot be matched safely.',
            diagram={'Example: saved answers\nDevice A: 2 reviews\nDevice B: the same 2 + 1 new', 'After successful sync\n3 reviews on each device\nNot 5\nRepeating sync adds no extra reviews.'}},
        {title='Saving reviews and Undo', text='FlipSide now checks the saved card before moving on from a normal review. This helps prevent lost or repeated answers. Your review schedule uses the same rules as before.\n\nIf you see "Could not verify this answer. The card remains pending.", the save is not confirmed. Read the rest of the message. If it asks you to retry, use the same button (Got it or Forgot), not the other one. Reopen FlipSide if asked.\n\nIf you see "Card reviewed, but statistics were not verified.", your review was saved. Do not answer the same review again just to fix the numbers. Check free storage and reopen FlipSide. Missing details can be recovered only if reliable records exist.\n\nA successful Undo restores the previous review date and removes the last answer from your learning history. It does not erase all reviews. If the card was restored but the statistics correction is waiting to be retried, reopen FlipSide. If recovery could not be verified, back up your settings and check the KOReader logs. Practice has a separate Undo practice action. It does not change normal review dates.',
            steps={'After a normal review, swipe right to the last answered card. On the finished screen, tap Reviewed cards if shown. Finish any current CRAM retry first.', 'Tap Undo, then Undo review. You can undo only the last answer in this session.', 'After successful Undo, you can answer the card again. To look at the last card without changing it, tap Continue instead.'},
            diagram={'Example: a saved normal review\nBefore answering: 3 reviews\nTap Got it: 4 reviews', 'Swipe right to the last answered card\nUndo   |   Continue', 'Undo the last review?\nUndo review', 'After successful Undo\n3 reviews again\nPrevious review date restored'}},
        {title='CRAM progress after sync', text='Completed CRAM cards could disappear from the progress list after sync. FlipSide now uses the latest saved card list. It can restore missing completed progress when the cloud history and last verified copy agree, and the same card still exists. It does not create new answers or intentionally bring back deleted cards or reset progress. Sync may stop if the records do not prove what happened. Progress that was never saved cannot be recovered.'},
        {title='Safer cloud sync', text='Cloud sync checks the latest saved data before sending it. When syncing review history, Dropbox errors count as a missing file only if Dropbox says the file was not found. If review history or study time cannot be checked or saved, Stats reports a failure. Other groups may still succeed.\n\nSix groups can sync: Flashcards, CRAM, Statistics (review history and study time), Calendar, Dictionary and Saved meanings. Sync is not a backup. Keep a separate backup and use the same update on both devices.',
            steps={'Set up KOReader Cloud storage first. Open Setup, Sync, then Sync settings. Select a group and tap Cloud folder. Use the same account and folder for that group on both devices. Dictionary and Saved meanings share a folder. Calendar uses the Statistics folder unless you choose another.', 'To sync everything, return to the FlipSide menu and tap Cloud sync. To sync only one group, select it in Sync settings and tap Sync now.', 'Wait for the result. Cloud sync: 6/6 complete means all six groups succeeded. A single group sync shows 1/1 complete if it succeeds.', 'If the result lists Failed groups, check your connection and folders. Retry the failed groups or sync again. If a timeout message asks you to restart KOReader, restart before retrying.'},
            diagram={'FlipSide menu\nCloud sync', 'Synchronizing…', 'Success example\nCloud sync: 6/6 complete', 'Partial result example\nCloud sync: 5/6 complete\nFailed: Stats', 'Check the Statistics folder.\nSetup  ›  Sync  ›  Sync settings\nStatistics  ›  Sync now'}},
        {title='Bookshelf notification conflict', text='A Bookshelf notification could leave the library visible while taps went to invisible FlipSide cards. Brief notifications can now stay on screen while FlipSide opens. If a dialog blocks opening, FlipSide cancels the attempt instead of closing the other dialog. These safeguards passed simulated tests. Testing on real devices is still needed.',
            steps={'Open FlipSide as usual. You do not need to turn off Bookshelf notifications.', 'If a dialog blocks the opening, close it normally and open FlipSide again. Wait until the cards are visible before using them.', 'If the library stays visible but taps open hidden controls, stop tapping and restart KOReader. If it happens again, report your device, KOReader version and what you were doing. Remove private information before sharing log details.'},
            diagram={'Bookshelf library\nBrief notification', 'Open FlipSide\nWait for the card screen', 'Normal opening\nFlashcard visible\nReady to review', 'If a dialog blocks opening\nClose the dialog, then try again.'}},
    },
    compatibility={
        {title='Other KOReader plugins', text='FlipSide no longer uses its old global rule to change screen updates requested by KOReader or other plugins. This removes one source of screen conflicts. FlipSide still uses its own screen updates. Other windows on e-ink devices may briefly flash to clear the screen. These changes do not guarantee compatibility with every plugin.'},
    },
}}}
-- Older entries may still contain plain strings. Keep them readable as titles.
function M.groups(releases)
    local out={}
    for _,category in ipairs(M.categories) do
        local group={id=category[1],title=category[2],items={}}
        for i=#releases,1,-1 do
            for j,item in ipairs(releases[i].sections[category[1]] or {}) do
                local entry=type(item)=='table' and item or {title=item,text=item}
                group.items[#group.items+1]={id=category[1]..':'..releases[i].id..':'..j,
                    title=entry.title,text=entry.text,steps=entry.steps,diagram=entry.diagram}
            end
        end
        if #group.items>0 then out[#out+1]=group end
    end
    return out
end
function M.toggle(state,group,item)
    if item then
        if state.expanded==item then state.expanded=nil else state.expanded=item end
    else
        state.closed[group]=not state.closed[group]
        if state.closed[group] and state.expanded and state.expanded:sub(1,#group+1)==group..':' then state.expanded=nil end
    end
end
local function acknowledged(settings)
    return tonumber(settings:readSetting(M.setting)) or 0
end
function M.pending(settings, releases)
    local seen=acknowledged(settings)
    local list={}
    for _, release in ipairs(releases or M.releases) do
        if release.id>seen then list[#list+1]=release end
    end
    table.sort(list,function(a,b) return a.id<b.id end)
    return #list>0 and list or nil
end
-- Physical-test release only: replay this public version's notes without
-- rolling back the saved acknowledgement or duplicating skipped releases.
-- Future releases omit preview_full_notes to resume unread-only display.
function M.displayReleases(pending, releases)
    local latest=pending and pending[#pending]
    if not latest or not latest.preview_full_notes then return pending end
    local by_id={}
    for _,release in ipairs(pending) do by_id[release.id]=release end
    for _,release in ipairs(releases or M.releases) do
        if release.version==latest.version and release.id<=latest.id then by_id[release.id]=release end
    end
    local out={}
    for _,release in pairs(by_id) do out[#out+1]=release end
    table.sort(out,function(a,b) return a.id<b.id end)
    return out
end
-- Categories take precedence across skipped updates; omit empty categories.
function M.body(releases)
    local out={'FlipSide '..releases[#releases].version}
    for _, group in ipairs(M.groups(releases)) do
        local items={}
        for _,item in ipairs(group.items) do items[#items+1]='• '..item.title end
        out[#out+1]=group.title..'\n'..table.concat(items,'\n')
    end
    return table.concat(out,'\n\n')
end
function M.acknowledge(settings, id)
    local old=settings:readSetting(M.setting)
    if (tonumber(old) or 0)>=id then return true end
    local ok,err=pcall(function()
        assert(settings:saveSetting(M.setting,id)~=false,'save failed')
        assert(settings:flush()~=false,'flush failed')
    end)
    if not ok then
        -- Retain the notice after a failed write; allow retry.
        pcall(function()
            if old==nil then settings:delSetting(M.setting)
            else settings:saveSetting(M.setting,old) end
        end)
        return false,err
    end
    return true
end
-- One fixed shell and one native vertical scroll viewport. All row geometry
-- is measured from the actual native widgets; only visible rows accept taps.
function M.makeViewer(releases,confirm,active)
    local UI=require('ui/uimanager')
    local Device=require('device')
    local Screen=Device.screen
    local BB=require('ffi/blitbuffer')
    local Geom=require('ui/geometry')
    local Gesture=require('ui/gesturerange')
    local Input=require('ui/widget/container/inputcontainer')
    local Frame=require('ui/widget/container/framecontainer')
    local Center=require('ui/widget/container/centercontainer')
    local H=require('ui/widget/horizontalgroup')
    local V=require('ui/widget/verticalgroup')
    local HS=require('ui/widget/horizontalspan')
    local VS=require('ui/widget/verticalspan')
    local Text=require('ui/widget/textboxwidget')
    local Icon=require('ui/widget/iconwidget')
    local Line=require('ui/widget/linewidget')
    local Scroller=require('ui/widget/container/scrollablecontainer')
    local Smooth=require('flipside_ai_smooth_frame')
    local Typography=require('flipside_ai_batch_typography')
    local Dismiss=require('flipside_popup_dismiss')
    local root=require('lib.core.flipside_loader').root()
    local sw,sh=Screen:getWidth(),Screen:getHeight()
    local function px(n) return math.max(1,Screen:scaleBySize(n)) end
    local border,pad,gap=px(2),px(9),px(5)
    local width=math.floor(sw*.88)-2*(border+pad)
    local height=math.floor(sh*.78)-2*(border+pad)
    local scroll_bar=px(5)
    local body_w=width
    if width-3*scroll_bar<px(80) or height<px(100) then return nil end
    local n=math.min(Typography.SIZE,math.max(12,math.floor(height/18/px(1))))
    local gray=BB.Color8(210)
    local line_gray=BB.Color8(205)
    local white=BB.COLOR_WHITE
    local groups=M.groups(releases)
    local state={closed={},expanded=nil}
    local viewer, panel, scroll, footer, layout, rows, expand_rect, rect
    local fullscreen=false
    local screen_rect=Geom:new{x=0,y=0,w=sw,h=sh}
    local rebuilding=false
    local function text(label,w,size,bold,align,bg)
        return Text:new{text=label,width=math.max(1,w),face=Typography.face(size),bold=bold,
            alignment=align or 'left',justified=false,bgcolor=bg or white,fgcolor=BB.COLOR_BLACK}
    end
    local function frame(widget,bg,b,p)
        return Smooth.attach(Frame:new{widget,background=bg,color=BB.COLOR_BLACK,bordersize=b or 0,
            padding=p or 0,margin=0,radius=px(7)})
    end
    local function center(widget,w,h)
        return Center:new{widget,dimen=Geom:new{w=w,h=h or widget:getSize().h}}
    end
    local function icon(name,sz)
        return Icon:new{file=root..'assets/icons/'..name..'.svg',width=sz,height=sz,alpha=true}
    end
    local function space(h) return VS:new{width=h} end
    local function separator(w)
        return Line:new{background=line_gray,dimen=Geom:new{w=w,h=px(1)}}
    end
    -- Use the same icon family already shipped by the plugin.
    local icons={features='floating-ai',improvements='ai-up',interface='floating-style',
        performance='ai-shield-check',fixes='settings-gear',compatibility='ai-info'}
    local function row(g,item)
        local category=not item
        local expanded=category and not state.closed[g.id] or (not category and state.expanded==item.id)
        local inset=px(5)
        local isz=px(18)
        local bg=category and gray or white
        local roww=body_w-2*inset
        local label=item and item.title or g.title..' ('..#g.items..')'
        local leading=category and icons[g.id] or (expanded and 'ai-down' or 'ai-right')
        local trailing=category and isz+gap or 0
        local t=text(label,roww-isz-gap-trailing,n,category,'left',bg)
        local r=H:new{align='center',icon(leading,isz),HS:new{width=gap},t}
        if category then r[#r+1]=HS:new{width=gap};r[#r+1]=icon(expanded and 'ai-down' or 'ai-right',isz) end
        local h=math.max(px(32),r:getSize().h+2*inset)
        return frame(center(r,body_w,h),bg)
    end
    local function details(item)
        local v=V:new{align='left'}
        local dw=body_w-2*pad
        v[#v+1]=text(item.text or '',dw,n,false)
        if item.steps and #item.steps>0 then
            v[#v+1]=space(gap);v[#v+1]=text('How to use',dw,n,true)
            for i,step in ipairs(item.steps) do
                v[#v+1]=space(gap);v[#v+1]=text(i..'. '..step,dw,n,false)
            end
        end
        if item.diagram and #item.diagram>0 then
            v[#v+1]=space(gap);v[#v+1]=text('Quick guide',dw,n,true)
            for i,label in ipairs(item.diagram) do
                if i>1 then v[#v+1]=center(icon('ai-down',px(16)),dw) end
                local d=text(label,dw-2*gap-2*px(1),n,false,'center')
                v[#v+1]=frame(center(d,dw-2*gap-2*px(1),d:getSize().h+2*gap),white,px(1),gap)
            end
        end
        return frame(v,white,0,pad)
    end
    local viewport_h
    local function buildContent(content_width)
        body_w=content_width
        local body=V:new{align='left'}
        local hit,y={},0
        local function add(w,key,group,item)
            local h=w:getSize().h
            body[#body+1]=w
            if key then hit[#hit+1]={key=key,group=group,item=item,y=y,h=h} end
            y=y+h
        end
        for _,g in ipairs(groups) do
            add(row(g),g.id,g.id)
            if not state.closed[g.id] then
                for _,item in ipairs(g.items) do
                    add(row(g,item),item.id,g.id,item.id)
                    if state.expanded==item.id then add(details(item)) end
                    add(separator(body_w))
                end
            end
            add(space(gap))
        end
        return body,hit,y
    end
    local function buildBody()
        -- Measure at full width first. The native ScrollableContainer only
        -- reserves three scrollbar widths when vertical overflow exists.
        -- Reflow wrapped text at the reduced width before creating it, so
        -- vertical overflow cannot accidentally introduce horizontal scroll.
        local body,hit,y=buildContent(width)
        if y>viewport_h then
            if body.free then body:free() end
            body,hit,y=buildContent(width-3*scroll_bar)
        end
        -- Fill spare space so a shorter list always erases its old content.
        if y<viewport_h then
            body[#body+1]=space(viewport_h-y)
            y=viewport_h
        end
        local sc=Scroller:new{dimen=Geom:new{w=width,h=viewport_h},scroll_bar_width=scroll_bar,
            swipe_full_view=false,show_parent=viewer,body}
        return sc,hit,y
    end
    -- Reflow the same accordion in either mode. Keep the original font
    -- size and footer, and use the native scroll viewport for extra space.
    local function buildShell(full)
        local outer_border=full and 0 or border
        width=(full and sw or math.floor(sw*.88))-2*(outer_border+pad)
        height=(full and sh or math.floor(sh*.78))-2*(outer_border+pad)
        local button_w=px(40)
        local title=text("What's new",width-2*button_w,n+3,true,'center',gray)
        local header_h=math.max(title:getSize().h+2*gap,px(32))
        local expand_button=center(icon(full and 'settings-menu-shrink' or 'settings-menu-grow',px(23)),button_w,header_h)
        -- KOReader's CenterContainer:paintTo does not store screen x/y in
        -- dimen. Capture the actual painted button bounds, including padding.
        expand_rect=nil
        local paint_expand=expand_button.paintTo
        expand_button.paintTo=function(self,bb,x,y)
            expand_rect=Geom:new{x=x,y=y,w=button_w,h=header_h}
            return paint_expand(self,bb,x,y)
        end
        local header_row=H:new{align='center',HS:new{width=button_w},center(title,width-2*button_w,header_h),expand_button}
        local header=frame(center(header_row,width,header_h),gray)
        local version=text('FlipSide '..releases[#releases].version,width,n,true,'center')
        local hint=text('Tap a title to read more.',width,math.max(10,n-2),false,'center')
        local ft=text("Don't show again",width-2*pad,n,true,'center')
        footer=frame(center(ft,width-2*border,math.max(px(36),ft:getSize().h+2*gap)),white,border,0)
        viewport_h=height-header:getSize().h-version:getSize().h-hint:getSize().h-footer:getSize().h-4*gap
        if viewport_h<px(35) then return nil end
        scroll,rows=buildBody()
        layout=V:new{align='center',header,space(gap),version,hint,space(gap),scroll,space(gap),footer,space(gap)}
        if full then
            -- Square white edges cover the entire framebuffer, including
            -- the corners; do not draw a rounded popup frame in full screen.
            panel=Frame:new{layout,background=white,color=BB.COLOR_BLACK,bordersize=0,padding=pad,margin=0,radius=0}
        else
            panel=frame(layout,white,border,pad)
        end
        local size=panel:getSize()
        rect=Geom:new{x=math.floor((sw-size.w)/2),y=math.floor((sh-size.h)/2),w=size.w,h=size.h}
        return Center:new{dimen=Geom:new{w=sw,h=sh},panel}
    end
    local shell=buildShell(false)
    if not shell then return nil end
    viewer=Input:new{modal=true,covers_fullscreen=false,disable_double_tap=true,_vocab_no_flash_surface=true,shell}
    scroll.show_parent=viewer;viewer.cropping_widget=scroll
    local function dirty() UI:setDirty(viewer,function() return 'ui',panel.dimen or rect end) end
    local function close() UI:close(viewer) end
    viewer.onShow=dirty
    viewer.onCloseWidget=function()
        UI:setDirty('all',function() return 'ui',fullscreen and screen_rect or panel.dimen or rect end)
    end
    local function offset()
        if scroll.getScrolledOffset then return scroll:getScrolledOffset().y or 0 end
        return scroll._scroll_offset_y or 0
    end
    local function setOffset(sc,target)
        if sc.setScrolledOffset then sc:setScrolledOffset(Geom:new{x=0,y=target})
        else sc._scroll_offset_y=target end
    end
    local function toggleFullscreen()
        if rebuilding or not active() then return end
        rebuilding=true
        UI:nextTick(function()
            rebuilding=false
            if not active() then return end
            local old,old_scroll=viewer[1],scroll
            local old_offset=offset()
            -- Retain the nearest preceding row as a scroll anchor across
            -- line wrapping changes, including when inside an open guide.
            local anchor
            for _,r in ipairs(rows) do if r.y<=old_offset then anchor=r else break end end
            local fresh=buildShell(not fullscreen)
            if not fresh then return end
            fullscreen=not fullscreen
            local target=old_offset
            if anchor then
                for _,r in ipairs(rows) do
                    if r.key==anchor.key then target=r.y+old_offset-anchor.y;break end
                end
            end
            target=math.max(0,math.min(target,scroll[1]:getSize().h-viewport_h))
            setOffset(scroll,target)
            viewer[1]=fresh;scroll.show_parent=viewer;viewer.cropping_widget=scroll
            if old_scroll.onCloseWidget then old_scroll:onCloseWidget() end
            if old.free then old:free() end
            -- Repaint the uncovered background when shrinking as well as
            -- the new panel. Use the full screen region, not stale geometry.
            UI:setDirty('all',function() return 'ui',screen_rect end)
        end)
    end
    local function rebuild(hit)
        if rebuilding or not active() then return end
        rebuilding=true
        local anchor=hit.y-offset()
        UI:nextTick(function()
            rebuilding=false
            if not active() then return end
            M.toggle(state,hit.group,hit.item)
            local fresh,newrows,total=buildBody()
            local target=0
            for _,r in ipairs(newrows) do if r.key==hit.key then target=r.y-anchor;break end end
            target=math.max(0,math.min(target,total-viewport_h))
            setOffset(fresh,target)
            local old=scroll
            layout[6]=fresh;layout:resetLayout()
            scroll,rows=fresh,newrows;viewer.cropping_widget=fresh
            if old.onCloseWidget then old:onCloseWidget() end
            if old.free then old:free() end
            dirty()
        end)
    end
    viewer.ges_events={TapNews={Gesture:new{ges='tap',range=Geom:new{x=0,y=0,w=sw,h=sh}}}}
    viewer.onTapNews=function(self,_,ges)
        if not active() or rebuilding then return true end
        local pos=ges and ges.pos
        if not pos then return false end
        if Dismiss.outside(pos,panel.dimen or rect) then return Dismiss.dismiss(UI,self,close) end
        if expand_rect and not Dismiss.outside(pos,expand_rect) then toggleFullscreen();return true end
        if footer.dimen and not Dismiss.outside(pos,footer.dimen) then confirm();return true end
        local r=scroll.dimen
        if r and r.x and r.y and not Dismiss.outside(pos,r) and pos.x<r.x+body_w then
            local y=pos.y-r.y+offset()
            for _,hit in ipairs(rows) do if y>=hit.y and y<hit.y+hit.h then rebuild(hit);break end end
        end
        return true
    end
    if Device.hasKeys and Device:hasKeys() then
        viewer.key_events={CloseNews={{Device.input.group.Back}}}
        viewer.onCloseNews=function() if active() then close() end;return true end
    end
    Dismiss.mark(viewer,close)
    return viewer
end
function M.open(owner, settings)
    local releases=M.pending(settings)
    if not releases then return false end
    local UI=require('ui/uimanager')
    local Device=require('device')
    local Dismiss=require('flipside_popup_dismiss')
    local parent=owner._fs_floating_menu
    local function alive()
        return not owner._closing and not owner._sleep_paused and not Device.screen_saver_mode
            and UI:isWidgetShown(owner)
    end
    if not alive() or not parent or not UI:isWidgetShown(parent) or not Dismiss.isTop(UI,parent) then return false end
    local viewer
    local function confirm()
        if not alive() or not UI:isWidgetShown(viewer) or not Dismiss.isTop(UI,viewer) then return end
        local ok,err=M.acknowledge(settings,releases[#releases].id)
        if not ok then
            require('logger').warn('FlipSide: could not save release notes acknowledgement:',tostring(err))
            UI:show(require('ui/widget/infomessage'):new{text='Could not hide update notes. Please try again.'})
            return
        end
        UI:close(viewer)
        -- Rebuild only this menu through its existing entry point. No stale
        -- footer widget remains and no unrelated settings are reset.
        if UI:isWidgetShown(parent) then UI:close(parent) end
        UI:nextTick(function()
            if alive() and Dismiss.isTop(UI,owner) then owner:showMenu() end
        end)
    end
    viewer=M.makeViewer(M.displayReleases(releases),confirm,function() return alive() and viewer and UI:isWidgetShown(viewer) and Dismiss.isTop(UI,viewer) end)
    if not viewer then return false end
    require('flipside_floating_review_menu').beforeChild(owner)
    UI:show(viewer)
    return true
end
return M
