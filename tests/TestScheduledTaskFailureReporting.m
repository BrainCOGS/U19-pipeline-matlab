classdef TestScheduledTaskFailureReporting < matlab.unittest.TestCase
% Tests for reporting a nightly task's failure with and without a database
% connection (scheduled_task_db_connected). The Slack alert and the registry
% row both need the database; without the task's connection they must be
% skipped rather than let dj.conn log in with dj_local_conf.json. See
% TestScheduledTaskDbConnection for the regression context.
%
% Each test uses its own task name and checks only its own lines in the
% scheduled-task log, so the log is never deleted.

    properties
        TaskName
    end

    methods(TestMethodSetup)
        function setup(testCase)
            [~, unique_part] = fileparts(tempname);
            testCase.TaskName = ['TEST_failure_reporting_' unique_part];
            scheduled_task_db_connected(false);
            testCase.addTeardown(@() scheduled_task_db_connected(false));
        end
    end

    methods(Static)
        function ok = record_call(calls, varargin)
        % Records the call and, like send_slack_notification_rich, returns
        % true for a message Slack accepted.
            calls(sprintf('call%d', calls.Count + 1)) = varargin;
            ok = true;
        end
    end

    methods
        function lines = my_log_lines(testCase)
            txt = '';
            log_file = scheduled_task_log_path();
            if exist(log_file, 'file')
                txt = fileread(log_file);
            end
            lines = strsplit(txt, newline);
            lines = lines(contains(lines, testCase.TaskName));
        end

        function fn = recorder(~, calls)
            fn = @(varargin) TestScheduledTaskFailureReporting.record_call(calls, varargin{:});
        end
    end

    methods(Test)

        % ---- record_scheduled_task_run ----

        function testNoConnectionSkipsRegistryInsert(testCase)
            for successful = [0 1]
                testCase.verifyFalse(record_scheduled_task_run(testCase.TaskName, ...
                    successful, @(varargin) error('test:called', 'must not be called')));
            end
            lines = testCase.my_log_lines();
            testCase.verifyTrue(any(contains(lines, '[ERROR]') & ...
                contains(lines, 'no database connection')), ...
                'Skipping the registry row is not logged.');
        end

        function testConnectedInsertsTheRun(testCase)
            scheduled_task_db_connected(true);
            for successful = [1 0]
                calls = containers.Map();
                testCase.verifyTrue(record_scheduled_task_run(testCase.TaskName, ...
                    successful, testCase.recorder(calls)));
                testCase.verifyEqual(double(calls.Count), 1);
                testCase.verifyEqual(calls('call1'), {testCase.TaskName, successful});
            end
            testCase.verifyEmpty(testCase.my_log_lines(), ...
                'A recorded run should not log an error.');
        end

        function testInsertErrorIsLoggedNotThrown(testCase)
            scheduled_task_db_connected(true);
            testCase.verifyFalse(record_scheduled_task_run(testCase.TaskName, 1, ...
                @(varargin) error('MySQL:Error', 'Access denied for user')));
            lines = testCase.my_log_lines();
            testCase.verifyTrue(any(contains(lines, '[ERROR]') & ...
                contains(lines, 'Access denied')), ...
                'The failed insert is not logged with its error.');
        end

        % ---- notify_scheduled_task_failure ----

        function testNoConnectionSkipsSlack(testCase)
            notify_scheduled_task_failure(testCase.TaskName, 'rig-under-test', ...
                'connection failed', ...
                'slack_fn', @(varargin) error('test:called', 'must not be called'));
            lines = testCase.my_log_lines();
            testCase.verifyTrue(any(contains(lines, '[ERROR]') & ...
                contains(lines, 'connection failed')), ...
                'The failure itself is no longer logged.');
            testCase.verifyTrue(any(contains(lines, '[WARNING]') & ...
                contains(lines, 'Slack alert not sent')), ...
                'Skipping the Slack alert is not logged.');
        end

        function testConnectedSendsSlack(testCase)
            scheduled_task_db_connected(true);
            calls = containers.Map();
            notify_scheduled_task_failure(testCase.TaskName, 'rig-under-test', ...
                'copy failed', 'slack_fn', testCase.recorder(calls));
            testCase.verifyEqual(double(calls.Count), 1);
            args = calls('call1');
            testCase.verifyEqual(args{1}, 'dev_notifications');
            testCase.verifyFalse(any(contains(testCase.my_log_lines(), 'Slack alert not')));
        end

        function testUndeliveredSlackAlertIsLogged(testCase)
            % send_slack_notification_rich warns and returns false instead of
            % throwing (e.g. webhook missing), so the log must say so.
            scheduled_task_db_connected(true);
            notify_scheduled_task_failure(testCase.TaskName, 'rig-under-test', ...
                'copy failed', 'slack_fn', @(varargin) false);
            lines = testCase.my_log_lines();
            testCase.verifyTrue(any(contains(lines, '[WARNING]') & ...
                contains(lines, 'Slack alert not delivered')), ...
                'An alert Slack did not accept is not logged.');
        end

        function testSlackErrorIsStillOnlyAWarning(testCase)
            scheduled_task_db_connected(true);
            testCase.verifyWarning(@() notify_scheduled_task_failure( ...
                testCase.TaskName, 'rig-under-test', 'copy failed', ...
                'slack_fn', @(varargin) error('MySQL:Error', 'Access denied')), ...
                'notify_scheduled_task_failure:SlackFailed');
        end

    end
end
