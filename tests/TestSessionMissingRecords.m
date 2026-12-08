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
        function record_call(calls, varargin)
            calls(sprintf('call%d', calls.Count + 1)) = varargin;
        end

        function value = option(args, name)
            idx = find(strcmp(args(1:end-1), name), 1);
            value = args{idx + 1};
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

        % ---- the regression: nothing flags a session for a missing file ----

        function testMissingFileDoesNotFlagSessions(testCase)
            files = {'schemas/+acquisition/Session.m', ...
                     'schemas/+acquisition/SessionBlock.m', ...
                     'schemas/+behavior/TowersSession.m', ...
                     'scripts/copy_behavior_files/copy_remote_behavior_files.m'};
            for i = 1:numel(files)
                code = TestSessionMissingRecords.source(files{i});
                testCase.verifyEmpty(regexp(code, ...
                    'update\s*\([^;\n]*''(is_bad_session|invalid_session)''', 'once'), ...
                    sprintf('%s still flags sessions whose file is missing', files{i}));
            end
        end

        % ---- report_sessions_missing_records ----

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

        function testSameSessionsAreSentOncePerRepeatHours(testCase)
            calls = containers.Map();
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(missing, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(missing, hours(1), testCase.recorder(calls)));
            % Sessions being ingested (fewer missing) is not news either.
            testCase.verifyFalse(testCase.report(missing(1:2), hours(2), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(missing, hours(25), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 2);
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

        % ---- collate_messages: one message for many copy failures ----

        function testCollateMessagesListsEveryFailureUpToTheCap(testCase)
            lines = arrayfun(@(i) sprintf('file%d.mat: Access is denied', i), 1:12, ...
                'UniformOutput', false);
            msg = collate_messages(lines, 10);
            testCase.verifySubstring(msg, '12 failure(s)');
            testCase.verifySubstring(msg, 'file1.mat: Access is denied');
            testCase.verifySubstring(msg, 'file10.mat');
            testCase.verifyEmpty(strfind(msg, 'file11.mat'));
            testCase.verifySubstring(msg, '... and 2 more');
            testCase.verifyEqual(collate_messages({}, 10), '');
        end

        % ---- wiring, checked at source level (needs a database to run) ----

        function testCopyJobsCollateTheirFailures(testCase)
            for f = {'scripts/copy_behavior_files/copy_remote_behavior_files.m', ...
                     'scripts/copy_video_files/copy_remote_video_files.m'}
                code = TestSessionMissingRecords.source(f{1});
                testCase.verifyNotEmpty(regexp(code, 'collate_messages\(', 'once'), ...
                    sprintf('%s reports only its last copy failure', f{1}));
            end
            % The video job sends one alert per run, not one per video type.
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_video_files/copy_video_files_script.m');
            testCase.verifyEqual(numel(regexp(code, 'notify_scheduled_task_failure\(')), 2, ...
                'copy_video_files_script should alert once for copy failures and once for an unhandled error');
        end

        function testFigCopyDoesNotHideAFailedBehaviorCopy(testCase)
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_single_behavior_file_cup.m');
            testCase.verifyEmpty(regexp(code, '\[status,\s*msg\]\s*=\s*copyfile\(local_fig_file', 'once'), ...
                'A successful .fig copy overwrites the status of the failed behavior file copy.');
        end

        function testPopulateTablesReportsMissingRecords(testCase)
            code = TestSessionMissingRecords.source('scripts/populate_tables.m');
            testCase.verifyNotEmpty(regexp(code, ...
                'report_sessions_missing_records\(find_sessions_missing_records\(\)\)', 'once'));
            % Still the last line, so populate errors include this step's.
            testCase.verifyNotEmpty(regexp(code, ...
                'report_populate_errors\(populate_errors\);?\s*$', 'once'));
        end

        function testChangedFilesParse(testCase)
            files = {'schemas/+acquisition/Session.m', ...
                     'schemas/+acquisition/SessionBlock.m', ...
                     'schemas/+behavior/TowersSession.m', ...
                     'scripts/copy_behavior_files/copy_remote_behavior_files.m', ...
                     'scripts/copy_behavior_files/copy_single_behavior_file_cup.m', ...
                     'scripts/copy_behavior_files/copy_behavior_files_script.m', ...
                     'scripts/copy_video_files/copy_remote_video_files.m', ...
                     'scripts/copy_video_files/copy_video_files_script.m', ...
                     'scripts/populate_tables.m', ...
                     'utils/miscelaneous/find_sessions_missing_records.m', ...
                     'utils/miscelaneous/report_sessions_missing_records.m', ...
                     'utils/miscelaneous/collate_messages.m'};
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
