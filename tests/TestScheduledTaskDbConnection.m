classdef TestScheduledTaskDbConnection < matlab.unittest.TestCase
% Tests for how the nightly scheduled tasks connect to the database.
%
% connect_scheduled_task_db is exercised with a stand-in for ViRMEn's
% connect_tech, so these run without a database or the ViRMEn repo. The
% wiring in the copy scripts is checked at source level, since they only run
% on the Windows rigs (hardcoded C:/Experiments paths).
%
% Regression context: on 185A-Rig1 the nightly copy_behavior_files job failed
% with
%   Error using mym
%   Access denied for user ' xxxx '@'_gateway' (using password: YES)
% before copying any file. Nothing connected before the first query, so
% dj.conn logged in with dj_local_conf.json, whose user and password were
% placeholders (" xxxx "). ViRMEn's own startup connects through
% connect_tech, which is why rig sessions worked and the nightly jobs did
% not. The failure alert and the registry insert then hit the same login,
% so the run ended with "Access denied" instead of the real error.

    properties(Constant)
        ConnectCall = '^\s*connect_scheduled_task_db\s*;?\s*$';
        RecordCall  = 'record_scheduled_task_run\s*\(\s*task_name\s*,\s*successful_task\s*\)';
    end

    methods(TestMethodSetup)
        function reset_connection_state(testCase)
            scheduled_task_db_connected(false);
            testCase.addTeardown(@() scheduled_task_db_connected(false));
        end
    end

    methods(Static)
        function code = script_code(relative_path)
        % Source without full-line comments.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            code = regexprep(code, '^\s*%[^\n]*', '', 'lineanchors');
        end

        function verify_in_order(testCase, relative_path, patterns)
        % Each pattern must match after the previous one.
            code = TestScheduledTaskDbConnection.script_code(relative_path);
            from = 1;
            for k = 1:numel(patterns)
                [~, stop] = regexp(code(from:end), patterns{k}, 'once', 'lineanchors');
                testCase.verifyNotEmpty(stop, sprintf( ...
                    '%s: "%s" is missing or out of order', relative_path, patterns{k}));
                if isempty(stop)
                    return;
                end
                from = from + stop;
            end
        end

        function ok = throw_like_missing_connect_tech() %#ok<STOUT>
            error('MATLAB:UndefinedFunction', ...
                'Unrecognized function or variable ''connect_tech''.');
        end

        function ok = throw_network_error() %#ok<STOUT>
            error('some:id', 'network is down');
        end
    end

    methods(Test)

        function testDbCopiesConnectBeforeTheirQueries(testCase)
        % Inside the task's try: startup (path setup), connect, then query.
        % The run is recorded after the catch.
            scripts = TestScheduledTaskScripts.ScriptFiles;
            copies  = {'copy_remote_behavior_files', 'copy_remote_video_files'};
            for i = 1:2
                TestScheduledTaskDbConnection.verify_in_order(testCase, scripts{i}, { ...
                    '^\s*try\s*$', '^\s*startup_scheduled_tasks\s*;?\s*$', ...
                    TestScheduledTaskDbConnection.ConnectCall, [copies{i} '\s*\('], ...
                    '^\s*catch\s+err\s*$', TestScheduledTaskDbConnection.RecordCall});
            end
        end

        function testNoDbCopyRunsWhenConnectionFails(testCase)
        % The noDB copy needs no database: a failed connection is caught on
        % its own, marks the task failed and is reported, then the copy runs.
            TestScheduledTaskDbConnection.verify_in_order(testCase, ...
                TestScheduledTaskScripts.ScriptFiles{3}, { ...
                '^\s*try\s*$', '^\s*startup_scheduled_tasks\s*;?\s*$', ...
                '^\s*try\s*$', TestScheduledTaskDbConnection.ConnectCall, ...
                '^\s*catch\s+\w+\s*$', 'successful_task\s*=\s*0', ...
                'notify_scheduled_task_failure', '^\s*end\s*$', ...
                'copy_noDB_backup_files\s*\(', '^\s*catch\s+err\s*$', ...
                TestScheduledTaskDbConnection.RecordCall});
        end

        function testRegistryIsOnlyWrittenThroughTheRecorder(testCase)
        % A direct insert could end the run with its own error.
            scripts = TestScheduledTaskScripts.ScriptFiles;
            for i = 1:numel(scripts)
                testCase.verifyEmpty(regexp( ...
                    TestScheduledTaskDbConnection.script_code(scripts{i}), ...
                    'insert_rig_scheduled_task_registry', 'once'), ...
                    sprintf('%s inserts into the registry directly', scripts{i}));
            end
        end

        function testStartupDoesNotConnect(testCase)
        % Connecting in the shared startup would let a failed connection stop
        % the noDB copy too.
            testCase.verifyEmpty(regexp( ...
                TestScheduledTaskDbConnection.script_code('startup_scheduled_tasks.m'), ...
                'connect_scheduled_task_db|connect_tech|dj\.conn', 'once'));
        end

        function testSucceedsWhenConnectTechConnects(testCase)
            for value = {1, true}
                scheduled_task_db_connected(false);
                connect_scheduled_task_db(@() value{1});
                testCase.verifyTrue(scheduled_task_db_connected());
            end
        end

        function testFailsClearlyUnlessConnectTechReturnsOne(testCase)
        % connect_tech swallows its own error and returns 0.
            for value = {0, false, [], [1 1], 'yes', NaN, 2}
                scheduled_task_db_connected(true);
                testCase.verifyError(@() connect_scheduled_task_db(@() value{1}), ...
                    'connect_scheduled_task_db:ConnectFailed');
                testCase.verifyFalse(scheduled_task_db_connected());
            end
        end

        function testFailsClearlyWhenConnectTechIsMissing(testCase)
            testCase.verifyError(@() connect_scheduled_task_db( ...
                @TestScheduledTaskDbConnection.throw_like_missing_connect_tech), ...
                'connect_scheduled_task_db:ConnectTechMissing');
            testCase.verifyFalse(scheduled_task_db_connected());
        end

        function testOtherConnectTechErrorsPropagate(testCase)
            testCase.verifyError(@() connect_scheduled_task_db( ...
                @TestScheduledTaskDbConnection.throw_network_error), 'some:id');
            testCase.verifyFalse(scheduled_task_db_connected());
        end

    end
end
