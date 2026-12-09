function ids = devs_slack_mention()
% DEVS_SLACK_MENTION The devs group's Slack id (lab.SlackGroups), to mention
% in an alert, as {id}; {} when it can't be read, so the alert is sent
% without the mention.

    ids = {};
    try
        ids = {fetch1(lab.SlackGroups & 'group_name="devs"', 'group_id')};
    catch
        % Send without the mention.
    end
end
