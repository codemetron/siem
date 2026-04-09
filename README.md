docker exec -it attacker hydra -l root -x 4:6:a ssh://beats

1. docker network create elastic
2. docker network ls
3. docker pull docker.elastic.co/elasticsearch/elasticsearch:9.2.3

4. docker run --name es01 --net elastic -p 9200:9200 -it -m 1GB -v $(pwd)/elastic.yml:/usr/share/elasticsearch/config/elasticsearch.yml docker.elastic.co/elasticsearch/elasticsearch:9.2.3

5. docker pull docker.elastic.co/kibana/kibana:9.2.3
6. docker run --name kib01 --net elastic -p 5601:5601 -e ELASTICSEARCH_HOSTS=http://es01:9200 -it -m 1GB -v $(pwd)/kibana.yml:/usr/share/elasticsearch/config/kibana.yml docker.elastic.co/kibana/kibana:9.2.3
7. docker pull docker.elastic.co/logstash/logstash:9.2.3
8. docker run --name logstash --net elastic -p 5044:5044 -e  ELASTICSEARCH_HOSTS=http://es01:9200 -v $(pwd)/logstash.conf:/usr/share/logstash/pipeline/logstash.conf
 -v $(pwd)/pipelines.yml:/usr/share/logstash/config/pipelines.yml docker.elastic.co/logstash/logstash:9.2.3
9. docker pull ubuntu:latest
10. docker run --name beats --net elastic ubuntu sleep infinity
11. docker exec -it beats /bin/bash
12. curl -SLfs https://artifacts.elastic.co/GPG-KEY-elasticsearch | gpg --dearmor -o /etc/apt/trusted.gpg.d/elastic.gpg
13. apt install apt-transport-https -y
14. echo "deb https://artifacts.elastic.co/packages/8.x/apt stable main" | tee -a /etc/apt/sources.list.d/elastic-8.x.list
15. apt update
16. find -name "filebeat.yml"
17. cd /etc/filebeat/
18. rm filebeat.yml
19. apt install -y rsyslog nano

```
