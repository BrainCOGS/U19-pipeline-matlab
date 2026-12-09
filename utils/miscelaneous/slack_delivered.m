function [delivered, reason] = slack_delivered(slack_fn, varargin)
% SLACK_DELIVERED Send a Slack message and say whether Slack accepted it.
%
%   [delivered, reason] = slack_delivered(slack_fn, webhook_name, ...)
%
%   Calls slack_fn (send_slack_notification_rich, or a stand-in in tests) with
%   the other arguments. It is delivered only when slack_fn returns true:
%   send_slack_notification_rich warns and returns false instead of throwing.
%   Never throws; an error from slack_fn becomes the reason.

    try
        delivered = isequal(slack_fn(varargin{:}), true);
        reason = 'Slack did not accept it (see the warning above)';
    catch err
        delivered = false;
        reason = err.message;
    end
end
