classdef TestSchedulePopulationReport < matlab.unittest.TestCase
% Tests that populate_schedule_for_tomorrow reports a night's events as one
% message per channel. It used to send a separate rig_scheduling message for
% each event (today empty and re-populated, today's fill failing) and kept
% today's fill failures out of the dev_notifications message.
%
% report_schedule_population is run with stand-ins for the Slack functions,
% so these run without a database.

    methods(Static)
        function failures = example_failures(n, date)
            failures = cell(1, n);
            for i = 1:n
                failures{i} = struct('index', i, 'subject_fullname', sprintf('subj%d', i), ...
                    'date', date, 'error_message', 'Duplicate entry');
            end
        end

        function calls = run_report(notes, failure_summary, failures)
            calls = containers.Map();
            report_schedule_population(notes, failure_summary, failures, ...
                'notify_fn', @(varargin) TestPopulateErrorReporting.record_call(calls, 'plain', varargin{:}), ...
                'rich_notify_fn', @(varargin) TestPopulateErrorReporting.record_call(calls, 'rich', varargin{:}), ...
                'mention_users', {'S123'});
        end
    end

    methods(Test)

        function testNothingToReportSendsNothing(testCase)
            calls = TestSchedulePopulationReport.run_report({}, {}, {});
            testCase.verifyEqual(double(calls.Count), 0);
        end

        function testOneMessagePerChannel(testCase)
            notes = {'Today (2026-12-08) was empty — re-populated from 2026-12-07 (25 entries).', ...
                     'Failed to populate today (2026-12-08) from 2026-12-07: 2 failures'};
            failure_summary = {'Today (2026-12-08), copied from 2026-12-07: *2 out of 25* failed', ...
                               'Tomorrow (2026-12-09): *1 out of 25* failed'};
            failures = [TestSchedulePopulationReport.example_failures(2, '2026-12-08'), ...
                        TestSchedulePopulationReport.example_failures(1, '2026-12-09')];
            calls = TestSchedulePopulationReport.run_report(notes, failure_summary, failures);
            testCase.verifyEqual(double(calls.Count), 2);

            plain = calls('call1');
            testCase.verifyEqual(plain(1:2), {'plain', 'rig_scheduling'});
            testCase.verifySubstring(plain{3}, 're-populated from 2026-12-07');
            testCase.verifySubstring(plain{3}, 'Failed to populate today');

            rich = calls('call2');
            testCase.verifyEqual(rich(1:2), {'rich', 'dev_notifications'});
            text = TestPopulateErrorReporting.option(rich, 'text');
            testCase.verifySubstring(text, '*2 out of 25* failed');
            testCase.verifySubstring(text, 'Tomorrow (2026-12-09): *1 out of 25* failed');
            sections = TestPopulateErrorReporting.option(rich, 'sections');
            testCase.verifyNumElements(sections, 3);
            testCase.verifySubstring(sections{3}.text, '2026-12-09');
            testCase.verifyEqual(TestPopulateErrorReporting.option(rich, 'mention_users'), {'S123'});
        end

        function testNotesOnlySendsOnlyRigScheduling(testCase)
            calls = TestSchedulePopulationReport.run_report( ...
                {'No schedule entries found for today (2026-12-08) nor in previous five days'}, {}, {});
            testCase.verifyEqual(double(calls.Count), 1);
            args = calls('call1');
            testCase.verifyEqual(args{2}, 'rig_scheduling');
        end

        function testFailureDetailsAreCapped(testCase)
            calls = TestSchedulePopulationReport.run_report({}, ...
                {'Tomorrow (2026-12-09): *8 out of 25* failed'}, ...
                TestSchedulePopulationReport.example_failures(8, '2026-12-09'));
            testCase.verifyEqual(double(calls.Count), 1);
            sections = TestPopulateErrorReporting.option(calls('call1'), 'sections');
            testCase.verifyNumElements(sections, 6);
            testCase.verifySubstring(sections{6}.text, '... and 3 more failures not shown');
        end

        function testSlackErrorIsAWarning(testCase)
            testCase.verifyWarning(@() report_schedule_population({'note'}, {}, {}, ...
                'notify_fn', @(varargin) error('test:slack', 'Slack is down')), ...
                'populate_schedule_for_tomorrow:SlackError');
        end

        function testFailuresSlackDidNotAcceptAreAWarning(testCase)
            % send_slack_notification_rich returns false instead of throwing.
            failures = TestSchedulePopulationReport.example_failures(1, '2026-12-09');
            testCase.verifyWarning(@() report_schedule_population({}, ...
                {'Tomorrow (2026-12-09): *1 out of 1* failed'}, failures, ...
                'rich_notify_fn', @(varargin) false, 'mention_users', {'S123'}), ...
                'populate_schedule_for_tomorrow:SlackError');
        end

        % ---- wiring, checked at source level (needs a database to run) ----

        function testTomorrowsExistingEntriesAreNotInsertedAgain(testCase)
            % populate_tables runs every hour; inserting tomorrow again would
            % fail on every entry and report them all.
            code = TestScheduledTaskScripts.source('scripts/populate_schedule_for_tomorrow.m');
            testCase.verifyNotEmpty(regexp(code, ['one_date = not_yet_scheduled\(one_date\);\s*' ...
                '\[failed_count, failed_entries\] = attempt_insert_schedule\(one_date\);'], 'once'));
            testCase.verifySubstring(code, ...
                'existing = fetch(scheduler.Schedule & struct(''date'', char(entries(1).date)));');
            testCase.verifySubstring(code, ...
                'key_of = @(e) sprintf(''%s|%s|%d'', char(e.date), e.location, e.timeslot);');
        end

        function testScheduleScriptSendsOnlyThroughTheReport(testCase)
            code = TestScheduledTaskScripts.source('scripts/populate_schedule_for_tomorrow.m');
            testCase.verifyEmpty(regexp(code, 'send_slack_notification', 'once'), ...
                'populate_schedule_for_tomorrow sends Slack messages outside report_schedule_population');
            testCase.verifyNotEmpty(regexp(code, 'report_schedule_population\(', 'once'));
            % What was collected is sent before an error is passed on, so a
            % failing later step doesn't drop the notes and failures so far.
            testCase.verifyNotEmpty(regexp(code, ['catch caught\s*end\s*' ...
                'report_schedule_population\(notes, failure_summary, failures\);\s*' ...
                'if ~isempty\(caught\)\s*rethrow\(caught\);'], 'once'));
            TestScheduledTaskScripts.verify_files_parse(testCase, ...
                {'scripts/populate_schedule_for_tomorrow.m', ...
                 'utils/miscelaneous/report_schedule_population.m'});
        end

    end
end
