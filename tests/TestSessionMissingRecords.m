classdef TestSessionMissingRecords < matlab.unittest.TestCase
% Tests for no longer flagging sessions whose behavior file is missing, and for
% the one Slack alert that lists sessions still missing records after 3 days
% (find_sessions_missing_records, report_sessions_missing_records).
%
% Regression context: rig 185A-Rig1's behavior files reached cup on
% 2026-12-07, weeks after the sessions, because the nightly copy job had been
% failing. Meanwhile behavior.TowersSession and acquisition.SessionBlock could
% not open the files and, once a session was 3 days old, set is_bad_session=1,
% so the sessions were never ingested once the files arrived. An audit found
% 933 sessions flagged this way since 2025-06 and 215 more marked
% invalid_session=1 (by acquisition.Session's 3-day rule and by the copy job
% when the rig had no local file). Every one of those files loads.
%
% The reporting is tested with a stand-in for send_slack_notification_rich and
% a temporary state file, so these run without a database.

    properties
        StateFile
        T0 = datetime(2026, 12, 8, 10, 0, 0)
    end

    methods(TestMethodSetup)
        function use_temporary_state_file(testCase)
            testCase.StateFile = [tempname '.mat'];
            testCase.addTeardown(@() delete_if_exists(testCase.StateFile));
        end
    end

    methods(Static)
        function ok = record_call(calls, varargin)
        % Records the call and, like send_slack_notification_rich, returns
        % true for a message Slack accepted.
            calls(sprintf('call%d', calls.Count + 1)) = varargin;
            ok = true;
        end

        function value = option(args, name)
            idx = find(strcmp(args(1:end-1), name), 1);
            value = args{idx + 1};
        end

        function missing = must_not_check() %#ok<STOUT>
        % Stand-in for find_sessions_missing_records that must not be run.
            error('test:called', 'must not be checked again today');
        end

        function code = source(relative_path)
        % Source without full-line comments.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            code = regexprep(code, '^\s*%[^\n]*', '', 'lineanchors');
        end

        function missing = example_missing()
            missing = struct( ...
                'subject_fullname', {'jk8386_jknpx11', 'jk8386_jknpx11', 'jk8386_jknpx13', 'efonseca_ef717'}, ...
                'session_date',     {'2026-12-03',     '2026-12-04',     '2026-12-04',     '2026-12-01'}, ...
                'session_number',   {0, 0, 0, 1}, ...
                'session_location', {'185A-Rig1',      '185A-Rig1',      '185A-Rig1',      '165A-miniVR-T-1'}, ...
                'missing_table',    {'behavior.TowersSession', 'behavior.TowersSession', ...
                                     'acquisition.Session', 'behavior.TowersBlock'}, ...
                'file_on_cup',      {false, false, true, true}, ...
                'is_finished',      {1, 1, 1, 0});
        end
    end

    methods
        function sent = report(testCase, missing, at, slack_fn)
            sent = report_sessions_missing_records(missing, ...
                'state_file', testCase.StateFile, 'slack_fn', slack_fn, ...
                'now', testCase.T0 + at);
        end

        function fn = recorder(~, calls)
            fn = @(varargin) TestSessionMissingRecords.record_call(calls, varargin{:});
        end
    end

    methods(Test)

        function testMissingFileDoesNotFlagSessions(testCase)
            files = {'schemas/+acquisition/Session.m', ...
                     'schemas/+acquisition/SessionBlock.m', ...
                     'schemas/+behavior/TowersSession.m', ...
                     'scripts/copy_behavior_files/copy_remote_behavior_files.m'};
            for i = 1:numel(files)
                code = TestSessionMissingRecords.source(files{i});
                if contains(files{i}, 'copy_remote_behavior_files')
                    % Only runs aborted before saving, in their own branch.
                    code = regexprep(code, 'elseif session_date <= latest_aborted\s*\n.*?\n    end', '');
                end
                testCase.verifyEmpty(regexp(code, ...
                    'update\s*\([^;\n]*''(is_bad_session|invalid_session)''', 'once'), ...
                    sprintf('%s still flags sessions whose file is missing', files{i}));
            end
        end

        function testNothingMissingSendsNothing(testCase)
            testCase.verifyFalse(testCase.report(struct([]), hours(0), ...
                @(varargin) error('test:called', 'must not be called')));
        end

        function testMissingSessionsAreSentInOneMessage(testCase)
            calls = containers.Map();
            testCase.verifyTrue(testCase.report( ...
                TestSessionMissingRecords.example_missing(), hours(0), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 1);
            args = calls('call1');
            testCase.verifyEqual(args{1}, 'automation_pipeline_error_notification');
            testCase.verifySubstring(TestSessionMissingRecords.option(args, 'text'), ...
                '4 session(s)');

            % One section per rig, the rig with the most sessions first.
            sections = TestSessionMissingRecords.option(args, 'sections');
            testCase.verifyNumElements(sections, 2);
            testCase.verifyEqual(sections{1}.title, ...
                '185A-Rig1: 3 session(s), 2026-12-03 to 2026-12-04');
            text = sections{1}.text;
            testCase.verifySubstring(text, 'behavior file not on cup: 2');
            testCase.verifySubstring(text, 'on cup but not ingested: 1');
            testCase.verifySubstring(text, 'jk8386_jknpx11 2026-12-03 #0: no behavior.TowersSession');
            testCase.verifySubstring(sections{2}.title, '165A-miniVR-T-1: 1 session(s)');
            testCase.verifySubstring(sections{2}.text, 'unfinished');
        end

        function testExamplesPerRigAreCapped(testCase)
            n = 12;
            missing = repmat(TestSessionMissingRecords.example_missing(), 1, 1);
            missing = repmat(missing(1), 1, n);
            for i = 1:n
                missing(i).session_date = sprintf('2026-11-%02d', i);
            end
            calls = containers.Map();
            testCase.report(missing, hours(0), testCase.recorder(calls));
            sections = TestSessionMissingRecords.option(calls('call1'), 'sections');
            testCase.verifySubstring(sections{1}.text, '... and 7 more');
            testCase.verifyEqual(numel(strfind(sections{1}.text, 'no behavior.TowersSession')), 5);
        end

        function testSameSessionsAreSentOncePerDay(testCase)
            calls = containers.Map();
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(missing, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(missing, hours(1), testCase.recorder(calls)));
            % Sessions being ingested (fewer missing) is not news either.
            testCase.verifyFalse(testCase.report(missing(1:2), hours(2), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(missing, hours(25), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 2);
        end

        function testCheckIsNotRunAgainOnADayAlreadyReported(testCase)
            % populate_tables runs every hour; the check looks at cup for
            % each session, so it runs once a day while sessions are missing.
            calls = containers.Map();
            find_fn = @() TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(find_fn, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report( ...
                @() error('test:called', 'must not be checked again today'), ...
                hours(5), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(find_fn, hours(24), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 2);
        end

        function testNightlyRunEndingEarlierStillSends(testCase)
            % The nightly populate ends at a different time each night: a run
            % 23.8 hours after the last alert, on the next day, sends it again.
            calls = containers.Map();
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(missing, hours(0), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(missing, hours(23.8), testCase.recorder(calls)));
        end

        function testSessionMovingToALaterTableIsNotNew(testCase)
            % Session X gains acquisition.Session but SessionBlock fails: it is
            % being ingested, not a new missing session.
            calls = containers.Map();
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(missing, hours(0), testCase.recorder(calls)));
            missing(3).missing_table = 'acquisition.SessionBlock';
            testCase.verifyFalse(testCase.report(missing, hours(1), testCase.recorder(calls)));
        end

        function testNewMissingSessionIsSentAtOnce(testCase)
            calls = containers.Map();
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(missing(1:3), hours(0), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(missing, hours(1), testCase.recorder(calls)));
        end

        function testCaughtUpIsAnnouncedOnce(testCase)
            calls = containers.Map();
            testCase.verifyTrue(testCase.report( ...
                TestSessionMissingRecords.example_missing(), hours(0), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(struct([]), hours(1), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(struct([]), hours(2), testCase.recorder(calls)));
            testCase.verifySubstring(TestSessionMissingRecords.option(calls('call2'), 'title'), ...
                'caught up');
        end

        function testSlackErrorIsAWarningAndSentNextRun(testCase)
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyWarning(@() testCase.report(missing, hours(0), ...
                @(varargin) error('test:slack', 'Slack is down')), ...
                'report_sessions_missing_records:SlackFailed');
            calls = containers.Map();
            testCase.verifyTrue(testCase.report(missing, hours(1), testCase.recorder(calls)));
        end

        function testMessageSlackDidNotAcceptIsSentNextRun(testCase)
            % send_slack_notification_rich doesn't throw when the webhook is
            % missing or Slack answers with an error: it warns and returns
            % false. That message must not count as sent.
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyWarning(@() testCase.report(missing, hours(0), ...
                @(varargin) false), 'report_sessions_missing_records:SlackFailed');
            calls = containers.Map();
            testCase.verifyTrue(testCase.report(missing, hours(1), testCase.recorder(calls)));

            % The same for the "caught up" message.
            testCase.verifyWarning(@() testCase.report(struct([]), hours(2), ...
                @(varargin) false), 'report_sessions_missing_records:SlackFailed');
            testCase.verifyTrue(testCase.report(struct([]), hours(3), testCase.recorder(calls)));
        end

        function testCheckRunsOnceADayEvenWhenNothingIsSent(testCase)
            % Nothing missing, or the same sessions held back: the check
            % still isn't run again that day.
            none = TestSessionMissingRecords.example_missing();
            none = none([]);
            calls = containers.Map();
            not_again = @() TestSessionMissingRecords.must_not_check();
            testCase.verifyFalse(testCase.report(@() none, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(not_again, hours(5), testCase.recorder(calls)));
            testCase.verifyError(@() testCase.report(not_again, hours(24), ...
                testCase.recorder(calls)), 'test:called');
            testCase.verifyEqual(double(calls.Count), 0);

            delete(testCase.StateFile);
            report = @(fn, at) report_sessions_missing_records(fn, ...
                'state_file', testCase.StateFile, 'slack_fn', testCase.recorder(calls), ...
                'now', testCase.T0 + at, 'repeat_days', 2);
            find_fn = @() TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(report(find_fn, hours(0)));
            testCase.verifyFalse(report(find_fn, hours(24)));  % held back
            testCase.verifyFalse(report(not_again, hours(30)));
            testCase.verifyEqual(double(calls.Count), 1);
        end

        function testMalformedStateIsIgnored(testCase)
            % A state file this version didn't write means sending again,
            % not an error from a report that never throws.
            for bad = {struct('foo', 1), struct('ids', {{}}), 'text', ...
                       struct('ids', {{'a'}}, 'sent_at', '2026-12-07'), ...
                       struct('ids', {{'a'}}, 'sent_at', testCase.T0)}
                state = bad{1}; %#ok<NASGU>
                save(testCase.StateFile, 'state');
                calls = containers.Map();
                sent = testCase.verifyWarning(@() testCase.report( ...
                    TestSessionMissingRecords.example_missing(), hours(0), ...
                    testCase.recorder(calls)), 'report_sessions_missing_records:StateUnreadable');
                testCase.verifyTrue(sent);
                testCase.verifyEqual(double(calls.Count), 1);
            end
        end

        function testAlertSaysAtLeastMinAge(testCase)
            % Sessions exactly min_age_days old are listed.
            calls = containers.Map();
            testCase.report(TestSessionMissingRecords.example_missing(), hours(0), ...
                testCase.recorder(calls));
            text = TestSessionMissingRecords.option(calls('call1'), 'text');
            testCase.verifySubstring(text, 'at least 3 days after they ran');
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifySubstring(code, 'window = sprintf(''session_date <= "%s"''');
        end

        function testStateSurvivesReboots(testCase)
            code = TestSessionMissingRecords.source('utils/miscelaneous/report_sessions_missing_records.m');
            testCase.verifySubstring(code, 'fullfile(prefdir, ''u19_sessions_missing_records.mat'')');
        end

        function testRetryDoesNotDependOnIsFinished(testCase)
            % The rig sets is_finished only after its own database insert
            % succeeds, so a saved session can be unfinished. Whether a session
            % is retried, copied or reported must not depend on it.
            code = TestSessionMissingRecords.source('schemas/+acquisition/Session.m');
            testCase.verifyNotEmpty(regexp(code, ['keySource = +acquisition\.SessionStarted & ' ...
                'struct\(''invalid_session'', 0\);'], 'once'));
            testCase.verifyEmpty(strfind(code, 'is_finished'));
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m');
            testCase.verifyEmpty(regexp(code, 'fetch\([^;]*is_finished', 'once'), ...
                'the copy job leaves out files of unfinished sessions');
            % Missing files are listed for recent sessions only, finished or
            % not, so the copy job doesn't look for every one ever on cup.
            testCase.verifySubstring(code, 'recent = session_date >= oldest_checked;');
            testCase.verifyNotEmpty(regexp(code, 'if ~recent( && ~\w+)?\s*continue', 'once'), ...
                'the copy job looks for every missing file ever on cup each night');
        end

        function testCopyListDrains(testCase)
            % Bad sessions and other tasks' sessions never get a
            % TowersSession; they leave the copy job's list after 60 days
            % instead of being checked for ever.
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m');
            testCase.verifyNotEmpty(regexp(code, ['never_towers = proj\(acquisition\.Session & ' ...
                '''\(is_bad_session = 1 OR task <> "Towers"\)'' & \.\.\.\s*' ...
                'sprintf\(''session_date < CURDATE\(\) - INTERVAL %d DAY'', RECENT_DAYS\)\);'], 'once'));
            testCase.verifySubstring(code, ['to_copy = (acquisition.SessionStarted - ' ...
                'behavior.TowersSession - never_towers) & key;']);
            testCase.verifySubstring(code, 'session_info = fetch(to_copy, ''*'');');
        end

        function testRetriedSessionsAreAlwaysReported(testCase)
            % Sessions are retried with no age limit, so the alert has none
            % either: nothing is retried with nobody told.
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifySubstring(code, 'addParameter(p, ''max_age_days'', Inf');
            testCase.verifySubstring(code, 'if isfinite(opt.max_age_days)');
            testCase.verifySubstring(code, ...
                'started = acquisition.SessionStarted & window & ''invalid_session = 0'';');
        end

        function testEveryTaskIsIngestedAndReported(testCase)
            % AirPuffs and LinearTrack sessions were ingested into
            % acquisition.Session too, and its dependent tables need them.
            for f = {'schemas/+acquisition/Session.m', ...
                     'utils/miscelaneous/find_sessions_missing_records.m'}
                code = TestSessionMissingRecords.source(f{1});
                statement = regexp(code, '(keySource|started) = [^;]*;', 'match', 'once');
                testCase.verifyNotEmpty(statement, f{1});
                testCase.verifyEmpty(strfind(statement, 'task'), ...
                    sprintf('%s leaves out sessions of other tasks', f{1}));
            end
        end

        function testFlaggedSessionsLeaveTheAlert(testCase)
            % The alert says to set invalid_session / is_bad_session by hand,
            % so every check must drop sessions flagged either way.
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifyNotEmpty(regexp(code, ['towers = acquisition\.Session & proj\(started[^\n]*\.\.\.\s*' ...
                '''is_bad_session = 0'''], 'once'));
            testCase.verifyNotEmpty(regexp(code, ...
                'good_blocks = acquisition\.SessionBlock & ''is_bad_block = 0'' & proj\(towers\)', 'once'));
            testCase.verifySubstring(code, '''acquisition.Session'',      started - proj(acquisition.Session)');
            testCase.verifySubstring(code, '''acquisition.SessionBlock'', towers - proj(acquisition.SessionBlock)');
            testCase.verifySubstring(code, '''behavior.TowersSession'',   towers - proj(behavior.TowersSession)');
        end

        function testPartlyIngestedSessionsAreReported(testCase)
            % TowersBlock is compared block by block, so a session with only
            % some of its good blocks in TowersBlock is listed too.
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifyNotEmpty(regexp(code, ['good_blocks = acquisition\.SessionBlock[^;]*' ...
                'proj\(behavior\.TowersSession\);'], 'once'));
            testCase.verifySubstring(code, ...
                '''behavior.TowersBlock'',     good_blocks - proj(behavior.TowersBlock)');
        end

        function testPopulateTablesReportsMissingRecords(testCase)
            code = TestSessionMissingRecords.source('scripts/populate_tables.m');
            % Passed as a function, so it isn't run again on a day already
            % reported (populate_tables runs every hour).
            testCase.verifySubstring(code, ...
                'report_sessions_missing_records(@find_sessions_missing_records);');
            % Cup checks have a time budget.
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifySubstring(code, 'addParameter(p, ''file_check_seconds'', 120, @isnumeric);');
            testCase.verifySubstring(code, ...
                'if file_check_spent >= opt.file_check_seconds');
            % Newest first, so the ones left unknown are the oldest.
            testCase.verifySubstring(code, 'for i = fliplr(newest_first(:)'')');
            code = TestSessionMissingRecords.source('scripts/populate_tables.m');
            % Still the last line, so populate errors include this step's.
            testCase.verifyNotEmpty(regexp(code, ...
                'report_populate_errors\(populate_errors\);?\s*$', 'once'));
        end

        function testMissingFilesAreLogged(testCase)
            % The copy job no longer flags them; it logs them, collated.
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_behavior_files_script.m');
            testCase.verifySubstring(code, 'collate_messages(missing_files, 10, [], ''session(s)'')');
            testCase.verifyEmpty(strfind(code, 'strrep(collate_messages'));
        end

        function testChangedFilesParse(testCase)
            files = {'schemas/+acquisition/Session.m', ...
                     'schemas/+acquisition/SessionBlock.m', ...
                     'schemas/+behavior/TowersSession.m', ...
                     'scripts/copy_behavior_files/copy_remote_behavior_files.m', ...
                     'scripts/copy_behavior_files/copy_behavior_files_script.m', ...
                     'scripts/populate_tables.m', ...
                     'utils/miscelaneous/find_sessions_missing_records.m', ...
                     'utils/miscelaneous/report_sessions_missing_records.m'};
            for i = 1:numel(files)
                messages = checkcode(fullfile(TestScheduledTaskScripts.repo_root(), files{i}));
                bad = regexp({messages.message}, 'Parse error|unterminated|Invalid', 'once');
                testCase.verifyTrue(all(cellfun(@isempty, bad)), ...
                    sprintf('%s does not parse: %s', files{i}, strjoin({messages.message}, '; ')));
            end
        end

    end
end

function delete_if_exists(file)
    if exist(file, 'file')
        delete(file);
    end
end
