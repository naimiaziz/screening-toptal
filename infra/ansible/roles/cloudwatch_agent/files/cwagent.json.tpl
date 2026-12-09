{
  "agent": {
    "metrics_collection_interval": 60,
    "logfile": "/var/log/amazon/amazon-cloudwatch-agent/amazon-cloudwatch-agent.log"
  },
  "metrics": {
    "namespace": "CWAgent",
    "append_dimensions": {
      "AutoScalingGroupName": "${aws:AutoScalingGroupName}"
    },
    "aggregation_dimensions": [["AutoScalingGroupName"]],
    "metrics_collected": {
      "mem": { "measurement": ["mem_used_percent"] },
      "swap": { "measurement": ["swap_used_percent"] },
      "disk": {
        "measurement": ["used_percent", "inodes_free"],
        "resources": ["/"],
        "ignore_file_system_types": ["sysfs", "devtmpfs", "tmpfs", "overlay"]
      },
      "netstat": { "measurement": ["tcp_established", "tcp_time_wait"] }
    }
  },
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/log/conduit/app.log",
            "log_group_name": "$LOG_GROUP_APP",
            "log_stream_name": "{instance_id}/app",
            "timezone": "UTC"
          },
          {
            "file_path": "/var/log/conduit/bootstrap.log",
            "log_group_name": "$LOG_GROUP_SYSTEM",
            "log_stream_name": "{instance_id}/bootstrap",
            "timezone": "UTC"
          },
          {
            "file_path": "/var/log/conduit-ops/*.log",
            "log_group_name": "$LOG_GROUP_OPS",
            "log_stream_name": "{instance_id}/ops",
            "timezone": "UTC"
          },
          {
            "file_path": "/var/log/messages",
            "log_group_name": "$LOG_GROUP_SYSTEM",
            "log_stream_name": "{instance_id}/messages",
            "timezone": "UTC"
          },
          {
            "file_path": "/var/log/secure",
            "log_group_name": "$LOG_GROUP_SYSTEM",
            "log_stream_name": "{instance_id}/secure",
            "timezone": "UTC"
          },
          {
            "file_path": "/var/log/audit/audit.log",
            "log_group_name": "$LOG_GROUP_SYSTEM",
            "log_stream_name": "{instance_id}/audit",
            "timezone": "UTC"
          },
          {
            "file_path": "/var/log/cloud-init-output.log",
            "log_group_name": "$LOG_GROUP_SYSTEM",
            "log_stream_name": "{instance_id}/cloud-init",
            "timezone": "UTC"
          },
          {
            "file_path": "/var/log/amazon/ssm/amazon-ssm-agent.log",
            "log_group_name": "$LOG_GROUP_SYSTEM",
            "log_stream_name": "{instance_id}/ssm-agent",
            "timezone": "UTC"
          }
        ]
      }
    },
    "force_flush_interval": 5
  }
}
