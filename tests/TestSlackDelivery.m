classdef TestSlackDelivery < matlab.unittest.TestCase
% Tests that send_slack_notification_rich says whether Slack accepted a
% message, never throws, and cuts text Slack would reject (#104).

    methods(Test)

        function testSlackSenderReportsWhetherItSent(testCase)
            code = TestScheduledTaskScripts.source('utils/miscelaneous/send_slack_notification_rich.m');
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
            fit = TestScheduledTaskScripts.local_function(testCase, ...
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
            code = TestScheduledTaskScripts.source('utils/miscelaneous/send_slack_notification_rich.m');
            testCase.verifySubstring(code, ...
                'field_item.text = fit_block_text([''*'' field.title ''*'' newline field.value], 2000);');
        end

        function testChangedFilesParse(testCase)
            files = {'utils/miscelaneous/send_slack_notification_rich.m', ...
                     'utils/miscelaneous/slack_delivered.m', ...
                     'utils/miscelaneous/devs_slack_mention.m', ...
                     'utils/miscelaneous/notify_scheduled_task_failure.m', ...
                     'utils/miscelaneous/report_populate_errors.m'};
            TestScheduledTaskScripts.verify_files_parse(testCase, files);
        end

    end
end
