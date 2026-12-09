classdef TestSlackDelivery < matlab.unittest.TestCase
% Tests that send_slack_notification_rich says whether Slack accepted a
% message, never throws, and cuts text Slack would reject (#104).

    methods(Static)
        function code = source(relative_path)
        % Source without full-line comments.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            code = regexprep(code, '^\s*%[^\n]*', '', 'lineanchors');
        end
    end

    methods
        function fn = local_function(testCase, relative_path, name)
        % A local function of a file, copied to a temporary folder so the
        % test can call it.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            body = regexp(code, ['function [^\n]*= ' name '\(.*?\nend\n'], 'match', 'once');
            testCase.assertNotEmpty(body, sprintf('%s has no local function %s', relative_path, name));
            folder = tempname;
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, 's'));
            fid = fopen(fullfile(folder, [name '.m']), 'w');
            fwrite(fid, body);
            fclose(fid);
            addpath(folder);
            testCase.addTeardown(@() rmpath(folder));
            fn = @(varargin) feval(name, varargin{:});
        end
    end

    methods(Test)

        function testSlackSenderReportsWhetherItSent(testCase)
            code = TestSlackDelivery.source('utils/miscelaneous/send_slack_notification_rich.m');
            testCase.verifyNotEmpty(regexp(code, '^function ok = send_slack_notification_rich', ...
                'once', 'lineanchors'));
            testCase.verifyNotEmpty(regexp(code, 'webwrite\([^\n]*\n\s*ok = true;', 'once'), ...
                'ok must be set only after webwrite succeeds');
        end

        function testSlackSenderNeverThrows(testCase)
            % Bad arguments are a warning and false, as the callers expect.
            ok = testCase.verifyWarning(@() send_slack_notification_rich( ...
                'no_such_webhook', 'title', 5), 'SlackNotification:BuildFailed');
            testCase.verifyFalse(ok);
        end

        function testLongSlackTextIsCutAtALineEnd(testCase)
            % Cut text doesn't leave a link or entity half open, and fields
            % keep within Slack's 2000 characters.
            fit = testCase.local_function( ...
                'utils/miscelaneous/send_slack_notification_rich.m', 'fit_block_text');

            short = 'short <https://x|link> &amp; text';
            testCase.verifyEqual(fit(short), short);
            lines = [repmat('a', 1, 2000) newline '<https://x|' repmat('b', 1, 2000) '>'];
            cut = fit(lines);
            testCase.verifyLessThanOrEqual(numel(cut), 3000);
            testCase.verifyTrue(startsWith(cut, [repmat('a', 1, 2000) newline '_...']));
            one_line = [repmat('a', 1, 2970) '<https://example.org|link>' repmat('c', 1, 100)];
            testCase.verifyEmpty(strfind(fit(one_line), '<'));
            one_line = [repmat('a', 1, 2978) '&amp;' repmat('c', 1, 100)];
            testCase.verifyEmpty(strfind(fit(one_line), '&'));
            testCase.verifyLessThanOrEqual(numel(fit(repmat('a', 1, 5000), 2000)), 2000);
            code = TestSlackDelivery.source('utils/miscelaneous/send_slack_notification_rich.m');
            testCase.verifySubstring(code, ...
                'field_item.text = fit_block_text([''*'' field.title ''*'' newline field.value], 2000);');
        end

        function testChangedFilesParse(testCase)
            files = {'utils/miscelaneous/send_slack_notification_rich.m', ...
                     'utils/miscelaneous/slack_delivered.m', ...
                     'utils/miscelaneous/devs_slack_mention.m', ...
                     'utils/miscelaneous/notify_scheduled_task_failure.m', ...
                     'utils/miscelaneous/report_populate_errors.m'};
            for i = 1:numel(files)
                messages = checkcode(fullfile(TestScheduledTaskScripts.repo_root(), files{i}));
                bad = regexp({messages.message}, 'Parse error|unterminated|Invalid', 'once');
                testCase.verifyTrue(all(cellfun(@isempty, bad)), ...
                    sprintf('%s does not parse: %s', files{i}, strjoin({messages.message}, '; ')));
            end
        end

    end
end
