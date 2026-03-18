function inspectNWBFile(nwbPath, options)
% inspectNWBFile - Load and display contents of an NWB file for verification.
%
% Reads the NWB file and prints a summary of all data, optionally comparing
% against the original processed .mat file to verify data integrity.
%
% Usage:
%   inspectNWBFile('sub-WT8_ses-12052019_fiberphotometry.nwb')
%   inspectNWBFile('file.nwb', originalMat='processed_WT8_12052019.mat')
%   inspectNWBFile('file.nwb', plot=true)
%
% Inputs:
%   nwbPath - path to .nwb file
%
% Name-value options:
%   originalMat - path to original processed_*.mat for comparison
%   plot        - if true, plot photometry signals and trial data (default: true)

arguments
    nwbPath char
    options.originalMat char = ''
    options.plot logical = true
end

%% Load NWB file
fprintf('Loading %s...\n', nwbPath);
nwb = nwbRead(nwbPath);

%% ---- General metadata ----
fprintf('\n========================================\n');
fprintf(' NWB FILE SUMMARY\n');
fprintf('========================================\n');
fprintf('  Identifier:    %s\n', nwb.identifier);
fprintf('  Description:   %s\n', nwb.session_description);
fprintf('  Institution:   %s\n', nwb.general_institution);
fprintf('  Lab:           %s\n', nwb.general_lab);

% Session start time
if isa(nwb.session_start_time, 'types.untyped.DataStub')
    sst = nwb.session_start_time.load();
else
    sst = nwb.session_start_time;
end
fprintf('  Session start: %s\n', char(sst));

%% ---- Subject ----
fprintf('\n--- Subject ---\n');
subj = nwb.general_subject;
if ~isempty(subj)
    fprintf('  ID:       %s\n', subj.subject_id);
    fprintf('  Species:  %s\n', subj.species);
    fprintf('  Sex:      %s\n', subj.sex);
    fprintf('  Age:      %s\n', subj.age);
    fprintf('  Genotype: %s\n', subj.genotype);
end

%% ---- Devices ----
fprintf('\n--- Devices ---\n');
devKeys = keys(nwb.general_devices);
for i = 1:length(devKeys)
    dev = nwb.general_devices.get(devKeys{i});
    fprintf('  %s: %s\n', devKeys{i}, dev.description);
end

%% ---- Acquisition (raw photometry) ----
fprintf('\n--- Acquisition (raw photometry) ---\n');
acqKeys = keys(nwb.acquisition);
for i = 1:length(acqKeys)
    ts = nwb.acquisition.get(acqKeys{i});
    data = loadTSData(ts);
    fprintf('  %s: %d samples, rate=%.2f Hz, range=[%.4f, %.4f], unit=%s\n', ...
        acqKeys{i}, length(data), ts.starting_time_rate, ...
        min(data), max(data), ts.data_unit);
end

%% ---- Processing: ophys (detrended photometry + baseline) ----
fprintf('\n--- Processing: ophys ---\n');
if nwb.processing.isKey('ophys')
    ophys = nwb.processing.get('ophys');
    ophysKeys = keys(ophys.nwbdatainterface);
    for i = 1:length(ophysKeys)
        ts = ophys.nwbdatainterface.get(ophysKeys{i});
        data = loadTSData(ts);
        fprintf('  %s: %d samples, range=[%.4f, %.4f], unit=%s\n', ...
            ophysKeys{i}, length(data), min(data), max(data), ts.data_unit);
    end
end

%% ---- Processing: behavior ----
fprintf('\n--- Processing: behavior ---\n');
if nwb.processing.isKey('behavior')
    beh = nwb.processing.get('behavior');
    behKeys = keys(beh.nwbdatainterface);
    for i = 1:length(behKeys)
        container = beh.nwbdatainterface.get(behKeys{i});
        if isprop(container, 'timeseries')
            tsKeys = keys(container.timeseries);
            for j = 1:length(tsKeys)
                ts = container.timeseries.get(tsKeys{j});
                data = loadTSData(ts);
                fprintf('  %s/%s: %d samples, range=[%.2f, %.2f]\n', ...
                    behKeys{i}, tsKeys{j}, length(data), min(data), max(data));
            end
        end
    end
end

%% ---- Trials ----
fprintf('\n--- Trials ---\n');
trials = nwb.intervals_trials;
if ~isempty(trials)
    nTrials = length(trials.id.data.load());
    fprintf('  Number of trials: %d\n', nTrials);
    fprintf('  Columns: %s\n', strjoin(trials.colnames, ', '));

    st = trials.start_time.data.load();
    et = trials.stop_time.data.load();
    fprintf('  Time range: %.2f to %.2f seconds\n', min(st), max(et));

    % Show summary of key columns
    colsToSummarize = {'chose_left', 'chose_right', 'was_rewarded', ...
        'is_photometry_trial', 'has_all_photometry_data'};
    for i = 1:length(colsToSummarize)
        col = colsToSummarize{i};
        if trials.vectordata.isKey(col)
            d = trials.vectordata.get(col).data.load();
            fprintf('  %s: %d/%d (%.1f%%)\n', col, sum(d), nTrials, 100*sum(d)/nTrials);
        end
    end
end

%% ---- Notes (params) and channel metadata ----
fprintf('\n--- Processing parameters (from notes) ---\n');
chMetaMap = containers.Map();  % key: channel label (e.g. 'greenL'), value: struct with sensor, virus, region
notes = nwb.general_notes;
if ~isempty(notes)
    try
        notesStruct = jsondecode(notes);
        if isfield(notesStruct, 'processingParams')
            p = notesStruct.processingParams;
            fprintf('  Mouse: %s\n', p.mouse);
            fprintf('  Date:  %s\n', p.date);
            fprintf('  Sample rate: %.2f Hz\n', p.finalSampleFreq);
            fprintf('  Samples: %d\n', p.finalSamples);
        end
        if isfield(notesStruct, 'channelMetadata')
            chMeta = notesStruct.channelMetadata;
            fprintf('\n--- Channel metadata ---\n');
            if isstruct(chMeta)
                % Could be a struct with field names as labels (e.g. greenR, redR)
                % or a struct array with a 'label' field
                labels = fieldnames(chMeta);
                if ~isempty(labels) && isfield(chMeta.(labels{1}), 'channel')
                    % Struct with label-named fields: chMeta.greenR, chMeta.redR, etc.
                    for ci = 1:length(labels)
                        label = labels{ci};
                        cm = chMeta.(label);
                        cm.label = label;  % add label field for consistency
                        fprintf('  %s (ch%d): sensor=%s, virus=%s, region=%s\n', ...
                            label, cm.channel, cm.sensor, cm.virus, cm.brainRegion);
                        chMetaMap(label) = cm;
                    end
                elseif isfield(chMeta, 'label')
                    % Struct array with explicit label field
                    for ci = 1:length(chMeta)
                        cm = chMeta(ci);
                        fprintf('  %s (ch%d): sensor=%s, virus=%s, region=%s\n', ...
                            cm.label, cm.channel, cm.sensor, cm.virus, cm.brainRegion);
                        chMetaMap(cm.label) = cm;
                    end
                end
            elseif iscell(chMeta)
                for ci = 1:length(chMeta)
                    cm = chMeta{ci};
                    label = cm.label;
                    fprintf('  %s (ch%d): sensor=%s, virus=%s, region=%s\n', ...
                        label, cm.channel, cm.sensor, cm.virus, cm.brainRegion);
                    chMetaMap(label) = cm;
                end
            end
        end
    catch
        fprintf('  (raw JSON, %d chars)\n', length(notes));
    end
end

%% ---- Compare with original .mat ----
if ~isempty(options.originalMat)
    fprintf('\n========================================\n');
    fprintf(' COMPARISON WITH ORIGINAL .MAT\n');
    fprintf('========================================\n');

    d = load(options.originalMat);
    fn = fieldnames(d);
    orig = d.(fn{1});

    % Compare raw signals
    fprintf('\n--- Raw signal comparison ---\n');
    channels = [1, 2, 5, 6];
    chanLabels = {'greenR', 'redR', 'greenL', 'redL'};
    acqNames = {'raw_photometry_greenR', 'raw_photometry_redR', ...
                'raw_photometry_greenL', 'raw_photometry_redL'};

    for i = 1:length(channels)
        ch = channels(i);
        if ch <= length(orig.signals_raw) && ~isempty(orig.signals_raw{ch})
            origData = orig.signals_raw{ch}(:);
            if nwb.acquisition.isKey(acqNames{i})
                nwbData = nwb.acquisition.get(acqNames{i}).data.load();
                maxDiff = max(abs(double(origData) - double(nwbData)));
                match = maxDiff < 1e-10;
                fprintf('  %s (ch%d): %s (max diff = %.2e)\n', ...
                    chanLabels{i}, ch, ternary(match, 'MATCH', 'MISMATCH'), maxDiff);
            else
                fprintf('  %s (ch%d): NOT IN NWB\n', chanLabels{i}, ch);
            end
        end
    end

    % Compare detrended signals
    fprintf('\n--- Detrended signal comparison ---\n');
    if nwb.processing.isKey('ophys')
        ophys = nwb.processing.get('ophys');
        detNames = {'detrended_photometry_greenR', 'detrended_photometry_redR', ...
                    'detrended_photometry_greenL', 'detrended_photometry_redL'};
        for i = 1:length(channels)
            ch = channels(i);
            if ch <= length(orig.signals) && ~isempty(orig.signals{ch})
                origData = orig.signals{ch}(:);
                if ophys.nwbdatainterface.isKey(detNames{i})
                    nwbData = ophys.nwbdatainterface.get(detNames{i}).data.load();
                    maxDiff = max(abs(double(origData) - double(nwbData)));
                    match = maxDiff < 1e-10;
                    fprintf('  %s (ch%d): %s (max diff = %.2e)\n', ...
                        chanLabels{i}, ch, ternary(match, 'MATCH', 'MISMATCH'), maxDiff);
                else
                    fprintf('  %s (ch%d): NOT IN NWB\n', chanLabels{i}, ch);
                end
            end
        end
    end

    % Compare trial count
    fprintf('\n--- Trial comparison ---\n');
    origTrials = height(orig.trialTable);
    nwbTrials = length(trials.id.data.load());
    fprintf('  Original: %d trials, NWB: %d trials — %s\n', ...
        origTrials, nwbTrials, ternary(origTrials == nwbTrials, 'MATCH', 'MISMATCH'));

    % Compare a few trial columns
    trialCols = {'choseLeft', 'wasRewarded', 'leftRewardProb'};
    nwbTrialCols = {'chose_left', 'was_rewarded', 'left_reward_prob'};
    for i = 1:length(trialCols)
        if ismember(trialCols{i}, orig.trialTable.Properties.VariableNames) && ...
                trials.vectordata.isKey(nwbTrialCols{i})
            origCol = double(orig.trialTable.(trialCols{i}));
            nwbCol = double(trials.vectordata.get(nwbTrialCols{i}).data.load());
            maxDiff = max(abs(origCol - nwbCol));
            match = maxDiff < 1e-10;
            fprintf('  %s: %s (max diff = %.2e)\n', ...
                trialCols{i}, ternary(match, 'MATCH', 'MISMATCH'), maxDiff);
        end
    end
end

%% ---- Plot ----
if options.plot
    fprintf('\nGenerating plots...\n');
    [~, nwbName, ~] = fileparts(nwbPath);
    plotNWBData(nwb, acqKeys, chMetaMap, nwbName);
end

fprintf('\nDone.\n');
end


%% Helper: load data from TimeSeries (handles DataStub)
function data = loadTSData(ts)
    if isa(ts.data, 'types.untyped.DataStub')
        data = ts.data.load();
    else
        data = ts.data;
    end
    data = double(data(:));
end

%% Helper: ternary operator
function result = ternary(condition, trueVal, falseVal)
    if condition
        result = trueVal;
    else
        result = falseVal;
    end
end

%% Helper: plot photometry and trial data
function plotNWBData(nwb, acqKeys, chMetaMap, nwbName)
    figure('Name', ['Raw Photometry — ' nwbName], 'Position', [100 100 1200 800], 'NumberTitle', 'off');

    nAcq = length(acqKeys);
    nRows = nAcq + 1;  % photometry channels + trial raster

    % Plot each raw photometry channel
    for i = 1:nAcq
        subplot(nRows, 1, i);
        ts = nwb.acquisition.get(acqKeys{i});
        data = loadTSData(ts);
        rate = ts.starting_time_rate;
        t = (0:length(data)-1) / rate;
        plot(t, data, 'LineWidth', 0.5);
        chLabel = channelLabelFromAcqKey(acqKeys{i});
        titleStr = buildChannelTitle(acqKeys{i}, chLabel, chMetaMap);
        ylabel(acqKeys{i}, 'Interpreter', 'none', 'FontSize', 9);
        title(titleStr, 'Interpreter', 'none');
        if i < nAcq
            set(gca, 'XTickLabel', []);
        end
    end

    % Plot trial events
    plotTrialRaster(nwb, nRows);
    xlabel('Time (seconds)');

    % Also plot detrended signals if available
    if nwb.processing.isKey('ophys')
        ophys = nwb.processing.get('ophys');
        ophysKeys = keys(ophys.nwbdatainterface);
        detKeys = ophysKeys(startsWith(ophysKeys, 'detrended_'));
        if ~isempty(detKeys)
            nDet = length(detKeys);
            figure('Name', ['Detrended Photometry — ' nwbName], 'Position', [150 150 1200 800], 'NumberTitle', 'off');
            for i = 1:nDet
                subplot(nDet + 1, 1, i);
                ts = ophys.nwbdatainterface.get(detKeys{i});
                data = loadTSData(ts);
                rate = ts.starting_time_rate;
                t = (0:length(data)-1) / rate;
                plot(t, data, 'LineWidth', 0.5);
                ylabel('z-score', 'FontSize', 9);
                chLabel = channelLabelFromAcqKey(detKeys{i});
                titleStr = buildChannelTitle(detKeys{i}, chLabel, chMetaMap);
                title(titleStr, 'Interpreter', 'none');
                if i < nDet
                    set(gca, 'XTickLabel', []);
                end
            end
            % Trial raster at bottom of detrended figure
            plotTrialRaster(nwb, nDet + 1);
            xlabel('Time (seconds)');
        end
    end
end

%% Helper: plot trial raster in the bottom subplot
function plotTrialRaster(nwb, nRows)
    subplot(nRows, 1, nRows);
    trials = nwb.intervals_trials;
    if ~isempty(trials)
        st = trials.start_time.data.load();
        rewarded = [];
        if trials.vectordata.isKey('was_rewarded')
            rewarded = logical(trials.vectordata.get('was_rewarded').data.load());
        end
        choseLeft = [];
        if trials.vectordata.isKey('chose_left')
            choseLeft = logical(trials.vectordata.get('chose_left').data.load());
        end

        hold on;
        for j = 1:length(st)
            if ~isempty(rewarded) && rewarded(j)
                color = [0 0.7 0];  % green = rewarded
            else
                color = [0.7 0 0];  % red = unrewarded
            end
            if ~isempty(choseLeft) && choseLeft(j)
                yPos = 1;  % left choices on top
            else
                yPos = 0;  % right choices on bottom
            end
            plot(st(j), yPos, '|', 'Color', color, 'MarkerSize', 10);
        end
        hold off;
        ylim([-0.5 1.5]);
        set(gca, 'YTick', [0 1], 'YTickLabel', {'Right', 'Left'});
        ylabel('Choice');
        title('Trial Events (green=rewarded, red=unrewarded)');
    end
end

%% Helper: extract channel label (e.g. 'greenL') from acquisition key
function label = channelLabelFromAcqKey(acqKey)
    % Keys are like 'raw_photometry_greenL' or 'detrended_photometry_greenR'
    parts = strsplit(acqKey, '_');
    label = parts{end};  % e.g. 'greenL', 'redR'
end

%% Helper: build a title string with channel name, sensor, and brain region
function titleStr = buildChannelTitle(keyName, chLabel, chMetaMap)
    if chMetaMap.isKey(chLabel)
        cm = chMetaMap(chLabel);
        sensor = cm.sensor;
        region = '';
        if isfield(cm, 'brainRegion') && ~strcmp(cm.brainRegion, 'unknown')
            region = cm.brainRegion;
        end
        if ~isempty(region)
            titleStr = sprintf('%s  —  %s in %s', keyName, sensor, region);
        else
            titleStr = sprintf('%s  —  %s', keyName, sensor);
        end
    else
        titleStr = keyName;
    end
end
